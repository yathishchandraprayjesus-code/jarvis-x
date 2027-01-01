import 'dart:async';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'native_bridge.dart';

class TaskCancelledException implements Exception {
  const TaskCancelledException([this.message = 'Task cancelled by user.']);
  final String message;

  @override
  String toString() => message;
}

typedef TaskWorkFn = Future<TaskExecutionOutcome> Function(
  TaskControlToken token,
  void Function(double progress, String step, {TaskStatus? status}) update,
);

typedef TaskRecoveryFactory = TaskWorkFn Function(AssistantTask task);

/// Per-task cooperative execution token supporting real pause, resume, and cancel.
class TaskControlToken {
  bool _paused = false;
  bool _cancelled = false;
  Completer<void>? _resumeCompleter;

  bool get isPaused => _paused;
  bool get isCancelled => _cancelled;

  void pause() {
    if (_cancelled || _paused) return;
    _paused = true;
    _resumeCompleter = Completer<void>();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    final c = _resumeCompleter;
    _resumeCompleter = null;
    if (c != null && !c.isCompleted) c.complete();
  }

  void cancel() {
    _cancelled = true;
    _paused = false;
    final c = _resumeCompleter;
    _resumeCompleter = null;
    if (c != null && !c.isCompleted) c.complete();
  }

  Future<void> checkpoint() async {
    if (_cancelled) throw const TaskCancelledException();
    while (_paused) {
      await _resumeCompleter?.future;
      if (_cancelled) throw const TaskCancelledException();
    }
  }
}

class _QueuedJob {
  _QueuedJob({
    required this.taskId,
    required this.token,
    required this.priority,
    required this.dependsOn,
    required this.resource,
    required this.work,
    required this.seq,
    this.timeout = const Duration(seconds: 90),
  });

  final String taskId;
  final TaskControlToken token;
  final TaskPriority priority;
  final List<String> dependsOn;
  final DeviceResource? resource;
  final TaskWorkFn work;
  final int seq;
  final Duration timeout;
}

/// Real concurrent task scheduler supporting:
/// - Priority queue (high > normal > low) with FIFO tie-breaking.
/// - Dependency DAG (`dependsOn`) with automatic dependency-failure isolation.
/// - Per-hardware-resource mutual exclusion (SCREEN, MIC, AUDIO, NETWORK).
/// - Max concurrency cap so independent jobs never exhaust device/DB pools.
/// - Automatic retry with backoff on transient exceptions (`maxRetries`).
/// - Recovery handler registry so interrupted/failed tasks loaded after restart
///   can genuinely be retried or resumed instead of silently no-oping.
/// - Cooperative pause, resume, cancel (propagating cancel to PhoneNativeAiBridge).
class ResourceScheduler extends ChangeNotifier {
  ResourceScheduler(this._bridge, {this.maxConcurrent = 4});

  final JarvisBridge _bridge;
  final int maxConcurrent;
  final Map<String, AssistantTask> _tasks = {};
  final Map<String, TaskControlToken> _tokens = {};
  final Map<String, TaskRecoveryFactory> _recoveryHandlers = {};
  final List<_QueuedJob> _pending = [];
  final Set<DeviceResource> _busyResources = {};
  final Set<String> _runningIds = {};
  int _seq = 0;
  bool _disposed = false;
  bool _pumping = false;

  List<AssistantTask> get tasks {
    final list = _tasks.values.toList();
    list.sort((a, b) {
      final pw = b.priority.weight.compareTo(a.priority.weight);
      if (a.status.isActive && b.status.isActive && pw != 0) return pw;
      return (b.updatedAt ?? '').compareTo(a.updatedAt ?? '');
    });
    return list;
  }

  List<AssistantTask> get activeTasks =>
      tasks.where((t) => t.status.isActive).toList();

  void registerRecoveryHandler(String recoveryKey, TaskRecoveryFactory factory) {
    _recoveryHandlers[recoveryKey] = factory;
  }

  bool canRetryTask(AssistantTask task) {
    if (task.status != TaskStatus.failed && task.status != TaskStatus.paused) {
      return false;
    }
    if (_tokens.containsKey(task.id)) return true;
    return task.recoveryKey != null && _recoveryHandlers.containsKey(task.recoveryKey);
  }

  Future<void> loadPersisted() async {
    final rows = await _bridge.listTasks(limit: 50);
    for (final row in rows) {
      final isInFlight = row.status == TaskStatus.running ||
          row.status == TaskStatus.planning ||
          row.status == TaskStatus.verifying ||
          row.status == TaskStatus.queued;
      final recoverable = row.recoveryKey != null && _recoveryHandlers.containsKey(row.recoveryKey);
      final recovered = isInFlight
          ? row.copyWith(
              status: TaskStatus.paused,
              stepLabel: recoverable
                  ? 'Interrupted on restart — tap Retry to continue.'
                  : 'Interrupted on restart — tap Cancel or re-run command.',
            )
          : row;
      _tasks[recovered.id] = recovered;
    }
    _safeNotify();
  }

  Future<AssistantTask> createExternalTask({
    required String title,
    required String agent,
    required String externalTool,
    required String summary,
    required int startedAtMs,
    String verificationNote = '',
    TaskPriority priority = TaskPriority.normal,
  }) async {
    final id = 'task_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';
    final now = DateTime.now().toUtc().toIso8601String();
    final task = AssistantTask(
      id: id,
      title: title,
      status: TaskStatus.waiting,
      assignedAgent: agent,
      summary: summary,
      progress: 0.5,
      stepLabel: 'Waiting for export in $externalTool',
      priority: priority,
      externalWorkflowTool: externalTool,
      workflowStartedAtMs: startedAtMs,
      verificationNote: verificationNote,
      createdAt: now,
      updatedAt: now,
    );
    await _commit(task);
    return task;
  }

  Future<AssistantTask> registerWaitingTask({
    required String id,
    required String title,
    required String assignedAgent,
    required String summary,
    required String stepLabel,
    bool requiresApproval = false,
    String policyCategory = 'CATEGORY_C_SENSITIVE_WRITE',
    TaskPriority priority = TaskPriority.high,
    String? waitingForPermission,
    String? recoveryKey,
    Map<String, dynamic> recoveryPayload = const {},
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final task = AssistantTask(
      id: id,
      title: title,
      status: TaskStatus.waiting,
      assignedAgent: assignedAgent,
      summary: summary,
      progress: 0.4,
      stepLabel: stepLabel,
      priority: priority,
      waitingForPermission: waitingForPermission,
      recoveryKey: recoveryKey,
      recoveryPayload: recoveryPayload,
      requiresApproval: requiresApproval,
      policyCategory: policyCategory,
      createdAt: now,
      updatedAt: now,
    );
    await _commit(task);
    return task;
  }

  /// Automatically resumes tasks waiting on a permission once Android reports it granted/bound.
  Future<int> resumeWaitingForPermission(String permissionKey) async {
    var resumed = 0;
    for (final t in _tasks.values.toList()) {
      if ((t.status == TaskStatus.waiting || t.status == TaskStatus.paused) &&
          t.waitingForPermission == permissionKey) {
        if (t.recoveryKey != null && _recoveryHandlers.containsKey(t.recoveryKey)) {
          await _commit(t.copyWith(clearWaitingPermission: true, stepLabel: 'Permission granted — resuming...'));
          final ok = await retryTask(t.id);
          if (ok) resumed++;
        } else {
          await _commit(t.copyWith(
            clearWaitingPermission: true,
            status: TaskStatus.completed,
            progress: 1.0,
            stepLabel: 'Permission granted — ready to run.',
            updatedAt: DateTime.now().toUtc().toIso8601String(),
          ));
          resumed++;
        }
      }
    }
    return resumed;
  }

  /// Marks any waiting external workflow task started at/before the verified export timestamp completed.
  Future<int> completeExternalWorkflows(int sinceEpochMs, String verifiedNote) async {
    var updated = 0;
    final snapshot = _tasks.values.toList();
    for (final t in snapshot) {
      if (t.status == TaskStatus.waiting &&
          t.externalWorkflowTool != null &&
          (t.workflowStartedAtMs == null || t.workflowStartedAtMs! <= sinceEpochMs + 1000)) {
        await _commit(t.copyWith(
          status: TaskStatus.completed,
          progress: 1.0,
          stepLabel: 'Export verified',
          verificationNote: verifiedNote,
          updatedAt: DateTime.now().toUtc().toIso8601String(),
        ));
        updated++;
      }
    }
    _pump();
    return updated;
  }

  Future<AssistantTask> submit({
    required String title,
    required String assignedAgent,
    DeviceResource? exclusiveResource,
    TaskPriority priority = TaskPriority.normal,
    List<String> dependsOn = const [],
    int maxRetries = 1,
    Duration timeout = const Duration(seconds: 90),
    String? recoveryKey,
    Map<String, dynamic> recoveryPayload = const {},
    String? dedupeKey,
    String summary = '',
    required TaskWorkFn work,
  }) async {
    // Prevent duplicate execution of identical active jobs.
    if (dedupeKey != null && dedupeKey.trim().isNotEmpty) {
      final existing = _tasks.values
          .where((t) => t.dedupeKey == dedupeKey && t.status.isActive)
          .firstOrNull;
      if (existing != null) return existing;
    }

    final id = 'task_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';
    final now = DateTime.now().toUtc().toIso8601String();
    final token = TaskControlToken();
    _tokens[id] = token;

    final waitingReason = dependsOn.isNotEmpty
        ? 'Waiting for dependencies...'
        : (exclusiveResource != null ? 'Waiting for ${exclusiveResource.name}...' : 'Queued...');

    final initial = AssistantTask(
      id: id,
      title: title,
      status: TaskStatus.queued,
      assignedAgent: assignedAgent,
      summary: summary,
      progress: 0.05,
      stepLabel: waitingReason,
      resource: exclusiveResource,
      priority: priority,
      dependsOn: dependsOn,
      maxRetries: maxRetries,
      recoveryKey: recoveryKey,
      recoveryPayload: recoveryPayload,
      dedupeKey: dedupeKey,
      createdAt: now,
      updatedAt: now,
    );
    await _commit(initial);

    _pending.add(
      _QueuedJob(
        taskId: id,
        token: token,
        priority: priority,
        dependsOn: dependsOn,
        resource: exclusiveResource,
        work: work,
        seq: _seq,
        timeout: timeout,
      ),
    );
    _pump();
    return _tasks[id] ?? initial;
  }

  void _pump() {
    if (_pumping || _disposed) return;
    _pumping = true;
    try {
      // Fail jobs cleanly if any prerequisite failed or was cancelled (failure isolation).
      var changed = true;
      while (changed) {
        changed = false;
        for (final job in List<_QueuedJob>.from(_pending)) {
          if (job.token.isCancelled) {
            _pending.remove(job);
            _tokens.remove(job.taskId);
            changed = true;
            continue;
          }
          final failedDep = job.dependsOn.where((depId) {
            final d = _tasks[depId];
            return d != null && (d.status == TaskStatus.failed || d.status == TaskStatus.cancelled);
          }).firstOrNull;
          if (failedDep != null) {
            _pending.remove(job);
            _tokens.remove(job.taskId);
            final cur = _tasks[job.taskId];
            if (cur != null && !cur.status.isTerminal) {
              unawaited(_commit(cur.copyWith(
                status: TaskStatus.failed,
                stepLabel: 'Dependency failed',
                errorMessage: 'Prerequisite task ($failedDep) did not complete.',
                updatedAt: DateTime.now().toUtc().toIso8601String(),
              )));
            }
            changed = true;
          }
        }
      }

      if (_runningIds.length >= maxConcurrent) return;

      _pending.sort((a, b) {
        final pw = b.priority.weight.compareTo(a.priority.weight);
        if (pw != 0) return pw;
        return a.seq.compareTo(b.seq);
      });

      final launchable = <_QueuedJob>[];
      final reserved = Set<DeviceResource>.from(_busyResources);
      for (final job in _pending) {
        if (_runningIds.length + launchable.length >= maxConcurrent) break;
        if (job.token.isPaused) continue;
        final depsMet = job.dependsOn.every((depId) => _tasks[depId]?.status == TaskStatus.completed);
        if (!depsMet) continue;
        if (job.resource != null && reserved.contains(job.resource)) continue;
        if (job.resource != null) reserved.add(job.resource!);
        launchable.add(job);
      }

      for (final job in launchable) {
        _pending.remove(job);
        _runningIds.add(job.taskId);
        if (job.resource != null) _busyResources.add(job.resource!);
        unawaited(_executeJob(job));
      }
    } finally {
      _pumping = false;
    }
  }

  Future<void> _executeJob(_QueuedJob job) async {
    final id = job.taskId;
    final token = job.token;

    void update(double progress, String step, {TaskStatus? status}) {
      final cur = _tasks[id];
      if (cur == null || cur.status.isTerminal || token.isCancelled) return;
      if (token.isPaused && status != TaskStatus.paused) return;
      final next = cur.copyWith(
        progress: progress.clamp(0.0, 1.0),
        stepLabel: step,
        status: status ?? (token.isPaused ? TaskStatus.paused : TaskStatus.running),
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      );
      _tasks[id] = next;
      _safeNotify();
      unawaited(_bridge.upsertTask(next));
    }

    try {
      await token.checkpoint();
      update(
        0.15,
        job.resource != null ? 'Acquired ${job.resource!.name}' : 'Running...',
        status: TaskStatus.running,
      );

      final curInitial = _tasks[id];
      final maxAttempts = (curInitial?.maxRetries ?? 1) + 1;
      TaskExecutionOutcome? finalOutcome;
      Object? lastError;

      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        try {
          await token.checkpoint();
          finalOutcome = await job.work(token, update).timeout(
            job.timeout,
            onTimeout: () => throw TimeoutException(
              'Timed out after ${job.timeout.inSeconds}s.',
              job.timeout,
            ),
          );
          break;
        } on TaskCancelledException {
          rethrow;
        } catch (err) {
          lastError = err;
          if (attempt < maxAttempts) {
            final cur = _tasks[id];
            if (cur != null && !cur.status.isTerminal) {
              await _commit(cur.copyWith(
                retryCount: attempt,
                stepLabel: err is TimeoutException
                    ? 'Timed out — retrying ($attempt/${maxAttempts - 1})...'
                    : 'Retrying ($attempt/${maxAttempts - 1}) after error...',
                updatedAt: DateTime.now().toUtc().toIso8601String(),
              ));
            }
            await Future<void>.delayed(Duration(milliseconds: 250 * attempt));
          }
        }
      }

      if (finalOutcome != null) {
        await _applyOutcome(id, finalOutcome);
      } else {
        final cur = _tasks[id];
        if (cur != null && !cur.status.isTerminal) {
          await _commit(cur.copyWith(
            status: TaskStatus.failed,
            stepLabel: 'Failed after $maxAttempts attempt(s)',
            errorMessage: lastError?.toString() ?? 'Unknown error',
            updatedAt: DateTime.now().toUtc().toIso8601String(),
          ));
        }
      }
    } on TaskCancelledException catch (e) {
      final cur = _tasks[id];
      if (cur != null) {
        await _commit(cur.copyWith(
          status: TaskStatus.cancelled,
          stepLabel: e.message,
          updatedAt: DateTime.now().toUtc().toIso8601String(),
        ));
      }
    } finally {
      _runningIds.remove(id);
      if (job.resource != null) _busyResources.remove(job.resource);
      _tokens.remove(id);
      _pump();
    }
  }

  Future<void> _applyOutcome(String id, TaskExecutionOutcome outcome) async {
    final cur = _tasks[id];
    if (cur == null || cur.status == TaskStatus.cancelled) return;
    await _commit(cur.copyWith(
      status: outcome.status,
      progress: outcome.status == TaskStatus.completed ? 1.0 : cur.progress,
      summary: outcome.summary.isNotEmpty ? outcome.summary : cur.summary,
      stepLabel: outcome.stepLabel,
      verificationNote: outcome.verificationNote,
      errorMessage: outcome.errorMessage,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    ));
  }

  Future<void> pauseTask(String id) async {
    final token = _tokens[id];
    final cur = _tasks[id];
    if (cur == null || cur.status.isTerminal) return;
    token?.pause();
    await _commit(cur.copyWith(
      status: TaskStatus.paused,
      stepLabel: 'Paused',
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    ));
  }

  Future<bool> resumeTask(String id) async {
    final cur = _tasks[id];
    if (cur == null || cur.status != TaskStatus.paused) return false;
    final token = _tokens[id];
    if (token != null) {
      token.resume();
      await _commit(cur.copyWith(
        status: _runningIds.contains(id) ? TaskStatus.running : TaskStatus.queued,
        stepLabel: _runningIds.contains(id) ? 'Resuming...' : 'Queued...',
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      ));
      _pump();
      return true;
    }
    return retryTask(id);
  }

  /// Retries an interrupted or failed task using its registered recovery handler.
  Future<bool> retryTask(String id) async {
    final cur = _tasks[id];
    if (cur == null || _runningIds.contains(id)) return false;
    final key = cur.recoveryKey;
    final factory = key != null ? _recoveryHandlers[key] : null;
    if (factory == null) return false;

    final token = TaskControlToken();
    _tokens[id] = token;
    final work = factory(cur);
    await _commit(cur.copyWith(
      status: TaskStatus.queued,
      progress: 0.05,
      stepLabel: 'Retrying...',
      errorMessage: '',
      retryCount: cur.retryCount + 1,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    ));
    _pending.add(
      _QueuedJob(
        taskId: id,
        token: token,
        priority: cur.priority,
        dependsOn: cur.dependsOn,
        resource: cur.resource,
        work: work,
        seq: ++_seq,
      ),
    );
    _pump();
    return true;
  }

  Future<void> cancelTask(String id) async {
    final token = _tokens[id];
    final cur = _tasks[id];
    if (cur == null || cur.status.isTerminal) return;
    token?.cancel();
    _pending.removeWhere((j) => j.taskId == id);
    if (cur.resource == DeviceResource.screen || cur.assignedAgent.contains('ai_to_ai')) {
      unawaited(_bridge.cancelPhoneAiSession());
    }
    await _commit(cur.copyWith(
      status: TaskStatus.cancelled,
      stepLabel: 'Cancelled by user',
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    ));
    _pump();
  }

  Future<void> markTaskStatus(
    String id,
    TaskStatus status, {
    String? summary,
    String? stepLabel,
    String? verificationNote,
    double? progress,
  }) async {
    final cur = _tasks[id];
    if (cur == null) return;
    await _commit(cur.copyWith(
      status: status,
      summary: summary,
      stepLabel: stepLabel,
      verificationNote: verificationNote,
      progress: progress,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    ));
    _pump();
  }

  Future<void> _commit(AssistantTask task) async {
    _tasks[task.id] = task;
    _safeNotify();
    await _bridge.upsertTask(task);
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _tokens.values) {
      t.cancel();
    }
    _pending.clear();
    super.dispose();
  }
}

class TaskExecutionOutcome {
  const TaskExecutionOutcome({
    required this.status,
    this.summary = '',
    this.stepLabel = '',
    this.verificationNote = '',
    this.errorMessage = '',
  });

  final TaskStatus status;
  final String summary;
  final String stepLabel;
  final String verificationNote;
  final String errorMessage;
}
