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

/// Serializes exclusive hardware resources (SCREEN, MIC, AUDIO) while letting
/// independent tasks (network research, storefront fetching, drafting) run
/// concurrently without colliding.
class ResourceScheduler extends ChangeNotifier {
  ResourceScheduler(this._bridge);

  final JarvisBridge _bridge;
  final Map<String, AssistantTask> _tasks = {};
  final Map<String, TaskControlToken> _tokens = {};
  final Map<DeviceResource, Future<void>> _locks = {};
  int _seq = 0;

  List<AssistantTask> get tasks {
    final list = _tasks.values.toList();
    list.sort((a, b) => (b.updatedAt ?? '').compareTo(a.updatedAt ?? ''));
    return list;
  }

  List<AssistantTask> get activeTasks =>
      tasks.where((t) => t.status.isActive).toList();

  Future<void> loadPersisted() async {
    final rows = await _bridge.listTasks(limit: 50);
    for (final row in rows) {
      // Mark interrupted in-flight tasks from previous process death honestly.
      final recovered = (row.status == TaskStatus.running ||
              row.status == TaskStatus.planning ||
              row.status == TaskStatus.verifying)
          ? row.copyWith(
              status: TaskStatus.paused,
              stepLabel: 'Paused after app restart — tap Retry or Cancel.',
            )
          : row;
      _tasks[recovered.id] = recovered;
    }
    notifyListeners();
  }

  Future<AssistantTask> createExternalTask({
    required String title,
    required String agent,
    required String externalTool,
    required String summary,
    required int startedAtMs,
    String verificationNote = '',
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
      requiresApproval: requiresApproval,
      policyCategory: policyCategory,
      createdAt: now,
      updatedAt: now,
    );
    await _commit(task);
    return task;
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
    return updated;
  }

  Future<AssistantTask> submit({
    required String title,
    required String assignedAgent,
    DeviceResource? exclusiveResource,
    String summary = '',
    required Future<TaskExecutionOutcome> Function(
      TaskControlToken token,
      void Function(double progress, String step, {TaskStatus? status}) update,
    ) work,
  }) async {
    final id = 'task_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';
    final now = DateTime.now().toUtc().toIso8601String();
    final token = TaskControlToken();
    _tokens[id] = token;

    final initial = AssistantTask(
      id: id,
      title: title,
      status: exclusiveResource != null ? TaskStatus.queued : TaskStatus.running,
      assignedAgent: assignedAgent,
      summary: summary,
      progress: 0.05,
      stepLabel: exclusiveResource != null
          ? 'Waiting for ${exclusiveResource.name}...'
          : 'Starting...',
      resource: exclusiveResource,
      createdAt: now,
      updatedAt: now,
    );
    await _commit(initial);

    unawaited(_execute(id, token, exclusiveResource, work));
    return initial;
  }

  Future<void> _execute(
    String id,
    TaskControlToken token,
    DeviceResource? resource,
    Future<TaskExecutionOutcome> Function(
      TaskControlToken token,
      void Function(double progress, String step, {TaskStatus? status}) update,
    ) work,
  ) async {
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
      notifyListeners();
      unawaited(_bridge.upsertTask(next));
    }

    try {
      await token.checkpoint();
      if (resource != null) {
        await _withResourceLock(resource, () async {
          await token.checkpoint();
          update(0.2, 'Acquired ${resource.name}', status: TaskStatus.running);
          final outcome = await work(token, update);
          await _applyOutcome(id, outcome);
        });
      } else {
        final outcome = await work(token, update);
        await _applyOutcome(id, outcome);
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
    } catch (e) {
      final cur = _tasks[id];
      if (cur != null) {
        await _commit(cur.copyWith(
          status: TaskStatus.failed,
          stepLabel: 'Failed',
          errorMessage: e.toString(),
          updatedAt: DateTime.now().toUtc().toIso8601String(),
        ));
      }
    } finally {
      _tokens.remove(id);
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

  Future<void> _withResourceLock(DeviceResource resource, Future<void> Function() body) async {
    final previous = _locks[resource] ?? Future<void>.value();
    final completer = Completer<void>();
    _locks[resource] = completer.future;
    await previous;
    try {
      await body();
    } finally {
      completer.complete();
    }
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

  Future<void> resumeTask(String id) async {
    final token = _tokens[id];
    final cur = _tasks[id];
    if (cur == null || cur.status != TaskStatus.paused) return;
    if (token != null) {
      token.resume();
      await _commit(cur.copyWith(
        status: TaskStatus.running,
        stepLabel: 'Resuming...',
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      ));
    }
  }

  Future<void> cancelTask(String id) async {
    final token = _tokens[id];
    final cur = _tasks[id];
    if (cur == null || cur.status.isTerminal) return;
    token?.cancel();
    await _commit(cur.copyWith(
      status: TaskStatus.cancelled,
      stepLabel: 'Cancelled by user',
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    ));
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
  }

  Future<void> _commit(AssistantTask task) async {
    _tasks[task.id] = task;
    notifyListeners();
    await _bridge.upsertTask(task);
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
