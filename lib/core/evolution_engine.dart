import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'native_bridge.dart';

/// Real, measurable telemetry for a single tool or AI app integration.
class ToolMetric {
  const ToolMetric({
    required this.toolName,
    this.runs = 0,
    this.successes = 0,
    this.failures = 0,
    this.verifiedCount = 0,
    this.totalDurationMs = 0,
    this.errorCounts = const {},
    this.lastStatus = '',
    this.lastRootCause = '',
    this.lastUpdatedAt = '',
  });

  final String toolName;
  final int runs;
  final int successes;
  final int failures;
  final int verifiedCount;
  final int totalDurationMs;
  final Map<String, int> errorCounts;
  final String lastStatus;
  final String lastRootCause;
  final String lastUpdatedAt;

  double get successRate => runs == 0 ? 0.0 : successes / runs;
  double get failureRate => runs == 0 ? 0.0 : failures / runs;
  double get smoothedScore => (successes + 1.0) / (runs + 2.0);
  double get avgDurationMs => runs == 0 ? 0.0 : totalDurationMs / runs;

  ToolMetric record({
    required bool ok,
    required int durationMs,
    String status = '',
    String errorCode = '',
    String rootCause = '',
    bool verified = false,
  }) {
    final nextErrors = Map<String, int>.from(errorCounts);
    if (!ok) {
      final key = errorCode.trim().isNotEmpty ? errorCode.trim() : 'UNKNOWN_ERROR';
      nextErrors[key] = (nextErrors[key] ?? 0) + 1;
    }
    return ToolMetric(
      toolName: toolName,
      runs: runs + 1,
      successes: successes + (ok ? 1 : 0),
      failures: failures + (ok ? 0 : 1),
      verifiedCount: verifiedCount + (verified ? 1 : 0),
      totalDurationMs: totalDurationMs + durationMs.clamp(0, 300000),
      errorCounts: nextErrors,
      lastStatus: status,
      lastRootCause: !ok ? rootCause : lastRootCause,
      lastUpdatedAt: DateTime.now().toUtc().toIso8601String(),
    );
  }

  Map<String, dynamic> toJson() => {
        'tool_name': toolName,
        'runs': runs,
        'successes': successes,
        'failures': failures,
        'verified_count': verifiedCount,
        'total_duration_ms': totalDurationMs,
        'error_counts': errorCounts,
        'last_status': lastStatus,
        'last_root_cause': lastRootCause,
        'last_updated_at': lastUpdatedAt,
      };

  factory ToolMetric.fromJson(Map<String, dynamic> json) {
    final rawErr = json['error_counts'];
    final errs = <String, int>{};
    if (rawErr is Map) {
      rawErr.forEach((k, v) => errs[k.toString()] = (v as num?)?.toInt() ?? 0);
    }
    return ToolMetric(
      toolName: json['tool_name']?.toString() ?? '',
      runs: (json['runs'] as num?)?.toInt() ?? 0,
      successes: (json['successes'] as num?)?.toInt() ?? 0,
      failures: (json['failures'] as num?)?.toInt() ?? 0,
      verifiedCount: (json['verified_count'] as num?)?.toInt() ?? 0,
      totalDurationMs: (json['total_duration_ms'] as num?)?.toInt() ?? 0,
      errorCounts: errs,
      lastStatus: json['last_status']?.toString() ?? '',
      lastRootCause: json['last_root_cause']?.toString() ?? '',
      lastUpdatedAt: json['last_updated_at']?.toString() ?? '',
    );
  }
}

class EvolutionRecord {
  const EvolutionRecord({
    required this.id,
    required this.component,
    required this.outcome, // 'SUCCESS' | 'FAILURE' | 'RECOVERY'
    required this.rootCause,
    required this.solutionOrStrategy,
    required this.appVersion,
    required this.timestamp,
  });

  final String id;
  final String component;
  final String outcome;
  final String rootCause;
  final String solutionOrStrategy;
  final String appVersion;
  final String timestamp;

  Map<String, dynamic> toJson() => {
        'id': id,
        'component': component,
        'outcome': outcome,
        'root_cause': rootCause,
        'solution': solutionOrStrategy,
        'app_version': appVersion,
        'timestamp': timestamp,
      };

  factory EvolutionRecord.fromJson(Map<String, dynamic> json) => EvolutionRecord(
        id: json['id']?.toString() ?? '',
        component: json['component']?.toString() ?? '',
        outcome: json['outcome']?.toString() ?? '',
        rootCause: json['root_cause']?.toString() ?? '',
        solutionOrStrategy: json['solution']?.toString() ?? '',
        appVersion: json['app_version']?.toString() ?? '',
        timestamp: json['timestamp']?.toString() ?? '',
      );
}

class ImprovementProposal {
  const ImprovementProposal({
    required this.id,
    required this.component,
    required this.title,
    required this.evidence,
    required this.proposedAction,
    required this.riskTier, // 'SAFE_WORKFLOW' | 'REQUIRES_APPROVAL' | 'BLOCKED_PROTECTED'
    this.status = 'OPEN', // OPEN | APPLIED | ROLLED_BACK | BLOCKED
  });

  final String id;
  final String component;
  final String title;
  final String evidence;
  final String proposedAction;
  final String riskTier;
  final String status;

  Map<String, dynamic> toJson() => {
        'id': id,
        'component': component,
        'title': title,
        'evidence': evidence,
        'proposed_action': proposedAction,
        'risk_tier': riskTier,
        'status': status,
      };

  factory ImprovementProposal.fromJson(Map<String, dynamic> json) => ImprovementProposal(
        id: json['id']?.toString() ?? '',
        component: json['component']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        evidence: json['evidence']?.toString() ?? '',
        proposedAction: json['proposed_action']?.toString() ?? '',
        riskTier: json['risk_tier']?.toString() ?? 'REQUIRES_APPROVAL',
        status: json['status']?.toString() ?? 'OPEN',
      );
}

class EvolutionCheckpoint {
  const EvolutionCheckpoint({
    required this.id,
    required this.label,
    required this.createdAt,
    required this.overallSuccessRate,
    required this.totalRuns,
    required this.avgLatencyMs,
    required this.strategyWeights,
  });

  final String id;
  final String label;
  final String createdAt;
  final double overallSuccessRate;
  final int totalRuns;
  final double avgLatencyMs;
  final Map<String, double> strategyWeights;

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'created_at': createdAt,
        'overall_success_rate': overallSuccessRate,
        'total_runs': totalRuns,
        'avg_latency_ms': avgLatencyMs,
        'strategy_weights': strategyWeights,
      };

  factory EvolutionCheckpoint.fromJson(Map<String, dynamic> json) {
    final rawW = json['strategy_weights'];
    final weights = <String, double>{};
    if (rawW is Map) {
      rawW.forEach((k, v) => weights[k.toString()] = (v as num?)?.toDouble() ?? 1.0);
    }
    return EvolutionCheckpoint(
      id: json['id']?.toString() ?? '',
      label: json['label']?.toString() ?? 'Checkpoint',
      createdAt: json['created_at']?.toString() ?? '',
      overallSuccessRate: (json['overall_success_rate'] as num?)?.toDouble() ?? 0.0,
      totalRuns: (json['total_runs'] as num?)?.toInt() ?? 0,
      avgLatencyMs: (json['avg_latency_ms'] as num?)?.toDouble() ?? 0.0,
      strategyWeights: weights,
    );
  }
}

/// Controlled, measurable Self-Improvement & Continuous Evolution Engine.
///
/// Design principles:
/// - Zero fake intelligence or claims of consciousness.
/// - Zero silent self-rewriting of compiled APK binaries or protected files.
/// - Stores telemetry, root causes, verified workflows, checkpoints, and
///   proposals inside existing SQLite `memories` (no schema migrations).
/// - Measures exact success rates, latencies, recurring errors, and before/after
///   checkpoint deltas to support safe keep-or-rollback decisions.
class EvolutionEngine extends ChangeNotifier {
  EvolutionEngine(this._bridge);

  final JarvisBridge _bridge;

  static const String appVersion = '1.1.0+30';
  static const String _keyTelemetry = 'evolution_telemetry_v1';
  static const String _keyCheckpoints = 'evolution_checkpoints_v1';
  static const String _keyWorkflows = 'evolution_verified_workflows_v1';
  static const List<String> _protectedPatterns = [
    'aihttpbridge',
    'securekeystore',
    'key.properties',
    '.jks',
    '.keystore',
    'jarvis_x_standalone.db',
    'signing',
  ];

  final Map<String, ToolMetric> _metrics = {};
  final List<EvolutionRecord> _records = [];
  final List<ImprovementProposal> _proposals = [];
  final List<EvolutionCheckpoint> _checkpoints = [];
  final Map<String, double> _strategyWeights = {};
  final Map<String, String> _verifiedWorkflows = {};
  bool _disposed = false;

  Map<String, ToolMetric> get metrics => Map.unmodifiable(_metrics);
  List<EvolutionRecord> get records => List.unmodifiable(_records);
  List<ImprovementProposal> get proposals => List.unmodifiable(_proposals);
  List<EvolutionCheckpoint> get checkpoints => List.unmodifiable(_checkpoints);
  Map<String, String> get verifiedWorkflows => Map.unmodifiable(_verifiedWorkflows);

  int get totalRuns => _metrics.values.fold(0, (a, b) => a + b.runs);
  int get totalSuccesses => _metrics.values.fold(0, (a, b) => a + b.successes);
  int get totalFailures => _metrics.values.fold(0, (a, b) => a + b.failures);
  double get overallSuccessRate => totalRuns == 0 ? 0.0 : totalSuccesses / totalRuns;
  double get overallAvgLatencyMs {
    if (totalRuns == 0) return 0.0;
    final totalMs = _metrics.values.fold(0, (a, b) => a + b.totalDurationMs);
    return totalMs / totalRuns;
  }

  /// Checks whether a proposed target violates protected-asset guardrails.
  static bool isProtectedTarget(String text) {
    final low = text.toLowerCase();
    return _protectedPatterns.any(low.contains);
  }

  Future<void> load() async {
    final rows = await _bridge.searchMemories('evolution_', limit: 20);
    for (final row in rows) {
      final key = row['key_name']?.toString() ?? '';
      final raw = row['content']?.toString() ?? '{}';
      try {
        final decoded = jsonDecode(raw);
        if (key == _keyTelemetry && decoded is Map<String, dynamic>) {
          _metrics.clear();
          final rawMetrics = decoded['metrics'];
          if (rawMetrics is Map) {
            rawMetrics.forEach((k, v) {
              if (v is Map<String, dynamic>) {
                _metrics[k.toString()] = ToolMetric.fromJson(v);
              }
            });
          }
          _records.clear();
          final rawRecords = decoded['records'];
          if (rawRecords is List) {
            for (final item in rawRecords.whereType<Map<String, dynamic>>()) {
              _records.add(EvolutionRecord.fromJson(item));
            }
          }
          final rawWeights = decoded['strategy_weights'];
          if (rawWeights is Map) {
            rawWeights.forEach((k, v) {
              _strategyWeights[k.toString()] = (v as num?)?.toDouble() ?? 1.0;
            });
          }
        } else if (key == _keyCheckpoints && decoded is List) {
          _checkpoints
            ..clear()
            ..addAll(decoded.whereType<Map<String, dynamic>>().map(EvolutionCheckpoint.fromJson));
        } else if (key == _keyWorkflows && decoded is Map) {
          _verifiedWorkflows
            ..clear()
            ..addAll(decoded.map((k, v) => MapEntry(k.toString(), v.toString())));
        }
      } catch (_) {
        // Ignore malformed legacy entry safely without wiping user data.
      }
    }
    _safeNotify();
  }

  Future<void> recordToolRun({
    required String toolName,
    String? appKey,
    required bool ok,
    required int durationMs,
    String status = '',
    String errorCode = '',
    String rootCause = '',
    bool verified = false,
    String strategyUsed = '',
  }) async {
    final key = (appKey != null && appKey.trim().isNotEmpty) ? '$toolName:$appKey' : toolName;
    final current = _metrics[key] ?? ToolMetric(toolName: key);
    _metrics[key] = current.record(
      ok: ok,
      durationMs: durationMs,
      status: status,
      errorCode: errorCode,
      rootCause: rootCause,
      verified: verified,
    );

    if (!ok || verified) {
      _records.insert(
        0,
        EvolutionRecord(
          id: 'ev_${DateTime.now().millisecondsSinceEpoch}_${_records.length}',
          component: key,
          outcome: ok ? (verified ? 'RECOVERY' : 'SUCCESS') : 'FAILURE',
          rootCause: ok ? '' : (rootCause.isNotEmpty ? rootCause : errorCode),
          solutionOrStrategy: strategyUsed.isNotEmpty ? strategyUsed : status,
          appVersion: appVersion,
          timestamp: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      if (_records.length > 40) _records.removeRange(40, _records.length);
    }

    // Update adaptive strategy weight gently (bounded [0.2, 2.0]).
    final curWeight = _strategyWeights[key] ?? 1.0;
    final nextWeight = (ok ? curWeight + 0.08 : curWeight - 0.12).clamp(0.2, 2.0);
    _strategyWeights[key] = double.parse(nextWeight.toStringAsFixed(3));

    _safeNotify();
    unawaited(_persistTelemetry());
  }

  Future<void> recordVerifiedWorkflow(String name, String stepsSummary) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) return;
    _verifiedWorkflows[cleanName] = stepsSummary.trim().takeMax(300);
    _safeNotify();
    await _bridge.saveMemory(
      _keyWorkflows,
      jsonEncode(_verifiedWorkflows),
      memoryType: 'evolution_workflow',
    );
  }

  /// Ranks installed AI apps using observed smoothed success rate & latency.
  List<String> rankAiApps(List<Map<String, dynamic>> discoveredApps, {String? excludeKey}) {
    final installed = discoveredApps
        .where((a) => a['installed'] == true)
        .map((a) => a['app_key']?.toString() ?? '')
        .where((k) => k.isNotEmpty && k != excludeKey)
        .toList();
    installed.sort((a, b) {
      final ma = _metrics['send_prompt_to_ai_app:$a'];
      final mb = _metrics['send_prompt_to_ai_app:$b'];
      final sa = (ma?.smoothedScore ?? 0.5) * (_strategyWeights['send_prompt_to_ai_app:$a'] ?? 1.0);
      final sb = (mb?.smoothedScore ?? 0.5) * (_strategyWeights['send_prompt_to_ai_app:$b'] ?? 1.0);
      final cmp = sb.compareTo(sa);
      if (cmp != 0) return cmp;
      return (ma?.avgDurationMs ?? 0).compareTo(mb?.avgDurationMs ?? 0);
    });
    return installed;
  }

  String? bestAlternativeAiApp(String failedKey, List<Map<String, dynamic>> discoveredApps) {
    final ranked = rankAiApps(discoveredApps, excludeKey: failedKey);
    return ranked.isEmpty ? null : ranked.first;
  }

  /// Analyzes real observed metrics, tasks, permissions, and app health to generate
  /// evidence-backed root-cause diagnostics & safe improvement proposals.
  List<ImprovementProposal> diagnose({
    required List<AssistantTask> tasks,
    required List<PermissionItem> permissions,
    required List<Map<String, dynamic>> aiApps,
  }) {
    final out = <ImprovementProposal>[];

    // 1. Repeated tool/app failures.
    for (final m in _metrics.values) {
      if (m.failures >= 2 && m.failureRate >= 0.4) {
        final topErr = m.errorCounts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final errLabel = topErr.isNotEmpty ? '${topErr.first.key} (${topErr.first.value}x)' : 'errors';
        final protected = isProtectedTarget(m.toolName);
        out.add(
          ImprovementProposal(
            id: 'prop_fail_${m.toolName}',
            component: m.toolName,
            title: 'High failure rate on ${m.toolName}',
            evidence: '${m.failures}/${m.runs} failed — top error: $errLabel.',
            proposedAction: m.toolName.startsWith('send_prompt_to_ai_app:')
                ? 'Prefer highest-scoring installed AI app and verify sign-in/Accessibility state before launch.'
                : 'Inspect root cause (${m.lastRootCause.isEmpty ? errLabel : m.lastRootCause}) and add targeted recovery.',
            riskTier: protected ? 'BLOCKED_PROTECTED' : 'SAFE_WORKFLOW',
          ),
        );
      } else if (m.runs >= 2 && m.avgDurationMs >= 10000) {
        out.add(
          ImprovementProposal(
            id: 'prop_slow_${m.toolName}',
            component: m.toolName,
            title: 'Slow execution on ${m.toolName}',
            evidence: 'Average duration ${(m.avgDurationMs / 1000).toStringAsFixed(1)}s over ${m.runs} runs.',
            proposedAction: 'Cache discovered metadata or tighten polling timeout to keep UI responsive.',
            riskTier: 'SAFE_WORKFLOW',
          ),
        );
      }
    }

    // 2. Repeatedly failed tasks in SQLite history.
    final failedTasks = tasks.where((t) => t.status == TaskStatus.failed).toList();
    if (failedTasks.length >= 2) {
      out.add(
        ImprovementProposal(
          id: 'prop_task_failures',
          component: 'scheduler',
          title: '${failedTasks.length} failed task(s) need root-cause review',
          evidence: 'Latest: ${failedTasks.first.title} (${failedTasks.first.errorMessage}).',
          proposedAction: 'Run Retry after resolving the underlying permission or network issue.',
          riskTier: 'SAFE_WORKFLOW',
        ),
      );
    }

    // 3. Permission blockers affecting automation.
    for (final p in permissions) {
      if (p.isRebindNeeded || p.isPermanentlyDenied) {
        out.add(
          ImprovementProposal(
            id: 'prop_perm_${p.key}',
            component: 'permissions:${p.key}',
            title: '${p.title} blocks autonomous execution',
            evidence: 'Current Android state: ${p.state}.',
            proposedAction: 'Open official Android Settings (${p.settingsHint}) — JARVIS X will auto-resume waiting tasks once granted.',
            riskTier: 'REQUIRES_APPROVAL',
          ),
        );
      }
    }

    // 4. Capability gap report (installed vs fallback-only AI apps).
    final installedCount = aiApps.where((a) => a['installed'] == true).length;
    if (aiApps.isNotEmpty && installedCount == 0) {
      out.add(
        const ImprovementProposal(
          id: 'prop_no_ai_apps',
          component: 'ai_to_ai',
          title: 'No native AI apps installed',
          evidence: '0 native AI/creative apps detected in app_capabilities.',
          proposedAction: 'Install Muse, ChatGPT, Claude, Canva, or Adobe Express for phone-native orchestration.',
          riskTier: 'REQUIRES_APPROVAL',
        ),
      );
    }

    _proposals
      ..clear()
      ..addAll(out);
    _safeNotify();
    return List.unmodifiable(_proposals);
  }

  /// Creates an evolution checkpoint capturing baseline metrics and strategy weights
  /// before changing workflow behavior so regressions can be rolled back safely.
  Future<EvolutionCheckpoint> createCheckpoint(String label) async {
    final cp = EvolutionCheckpoint(
      id: 'chk_${DateTime.now().millisecondsSinceEpoch}',
      label: label.trim().isEmpty ? 'Baseline checkpoint' : label.trim(),
      createdAt: DateTime.now().toUtc().toIso8601String(),
      overallSuccessRate: overallSuccessRate,
      totalRuns: totalRuns,
      avgLatencyMs: overallAvgLatencyMs,
      strategyWeights: Map<String, double>.from(_strategyWeights),
    );
    _checkpoints.insert(0, cp);
    if (_checkpoints.length > 10) _checkpoints.removeRange(10, _checkpoints.length);
    await _bridge.saveMemory(
      _keyCheckpoints,
      jsonEncode(_checkpoints.map((c) => c.toJson()).toList()),
      memoryType: 'evolution_checkpoint',
    );
    await _bridge.insertAuditLog('evolution.checkpoint', 'evolution_engine', cp.label);
    _safeNotify();
    return cp;
  }

  Map<String, dynamic> compareWithCheckpoint(String checkpointId) {
    final cp = _checkpoints.where((c) => c.id == checkpointId).firstOrNull;
    if (cp == null) {
      return {'ok': false, 'reason': 'Checkpoint not found.'};
    }
    final newRuns = totalRuns - cp.totalRuns;
    final rateDelta = overallSuccessRate - cp.overallSuccessRate;
    final latencyDelta = overallAvgLatencyMs - cp.avgLatencyMs;
    final recommendation = newRuns < 3
        ? 'INSUFFICIENT_DATA'
        : (rateDelta >= -0.02 ? 'KEEP' : 'ROLLBACK');
    return {
      'ok': true,
      'checkpoint_id': cp.id,
      'baseline_rate': cp.overallSuccessRate,
      'current_rate': overallSuccessRate,
      'success_rate_delta': double.parse(rateDelta.toStringAsFixed(4)),
      'avg_latency_delta_ms': latencyDelta.round(),
      'new_runs_since_checkpoint': newRuns,
      'recommendation': recommendation,
    };
  }

  Future<bool> rollbackToCheckpoint(String checkpointId) async {
    final cp = _checkpoints.where((c) => c.id == checkpointId).firstOrNull;
    if (cp == null) return false;
    _strategyWeights
      ..clear()
      ..addAll(cp.strategyWeights);
    await _persistTelemetry();
    await _bridge.insertAuditLog('evolution.rollback', 'evolution_engine', 'Rolled back strategy weights to ${cp.label}');
    _safeNotify();
    return true;
  }

  /// Concise summary fed into Gemini system instruction so future planning learns from reality.
  String toPromptContext() {
    if (totalRuns == 0 && _verifiedWorkflows.isEmpty) return '(no telemetry recorded yet)';
    final topIssues = _metrics.values
        .where((m) => m.failures > 0)
        .toList()
      ..sort((a, b) => b.failures.compareTo(a.failures));
    final lines = <String>[
      'Observed reliability: ${(overallSuccessRate * 100).toStringAsFixed(0)}% across $totalRuns tool run(s).',
    ];
    for (final issue in topIssues.take(3)) {
      lines.add(
        '- Avoid repeating failure on ${issue.toolName} (${issue.failures}x): ${issue.lastRootCause.isNotEmpty ? issue.lastRootCause : issue.lastStatus}',
      );
    }
    for (final wf in _verifiedWorkflows.entries.take(3)) {
      lines.add('- Verified workflow "${wf.key}": ${wf.value}');
    }
    return lines.join('\n');
  }

  Map<String, dynamic> summaryMap() => {
        'ok': true,
        'app_version': appVersion,
        'total_runs': totalRuns,
        'successes': totalSuccesses,
        'failures': totalFailures,
        'success_rate': double.parse(overallSuccessRate.toStringAsFixed(3)),
        'avg_latency_ms': overallAvgLatencyMs.round(),
        'open_proposals': _proposals.length,
        'checkpoints': _checkpoints.length,
        'verified_workflows': _verifiedWorkflows.length,
        'top_failure': _metrics.values
            .where((m) => m.failures > 0)
            .fold<ToolMetric?>(null, (best, m) => best == null || m.failures > best.failures ? m : best)
            ?.toolName,
      };

  Future<void> _persistTelemetry() async {
    final payload = jsonEncode({
      'metrics': _metrics.map((k, v) => MapEntry(k, v.toJson())),
      'records': _records.map((r) => r.toJson()).toList(),
      'strategy_weights': _strategyWeights,
    });
    await _bridge.saveMemory(_keyTelemetry, payload, memoryType: 'evolution_telemetry');
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

extension _StringTakeMax on String {
  String takeMax(int maxLen) => length <= maxLen ? this : substring(0, maxLen);
}
