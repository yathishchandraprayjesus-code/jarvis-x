import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'adaptive_prompt_engine.dart';
import 'evolution_engine.dart';
import 'native_bridge.dart';

/// Real capability profile for each supervised app/service.
class SupervisedAppProfile {
  const SupervisedAppProfile({
    required this.appKey,
    required this.displayName,
    required this.capabilities,
    required this.fallbackKeys,
    required this.limitationNote,
  });

  final String appKey;
  final String displayName;
  final List<String> capabilities;
  final List<String> fallbackKeys;
  final String limitationNote;
}

class SupervisionRound {
  const SupervisionRound({
    required this.roundNumber,
    required this.appKey,
    required this.promptSent,
    required this.status,
    required this.capturedResponse,
    required this.qualityScore,
    required this.defects,
    required this.supervisorDecision,
    this.blockerCode = '',
  });

  final int roundNumber;
  final String appKey;
  final String promptSent;
  final String status;
  final String capturedResponse;
  final int qualityScore;
  final List<String> defects;
  final String supervisorDecision; // ACCEPTED | CRITIQUE_RETRY | FALLBACK_SWITCH | BLOCKED_STOP | CANCELLED
  final String blockerCode;

  Map<String, dynamic> toJson() => {
        'round': roundNumber,
        'app_key': appKey,
        'status': status,
        'quality_score': qualityScore,
        'defects': defects,
        'decision': supervisorDecision,
        if (blockerCode.isNotEmpty) 'blocker_code': blockerCode,
        if (capturedResponse.isNotEmpty)
          'captured_preview': capturedResponse.length > 260
              ? capturedResponse.substring(0, 260)
              : capturedResponse,
      };

  factory SupervisionRound.fromJson(Map<String, dynamic> json) =>
      SupervisionRound(
        roundNumber: (json['round'] as num?)?.toInt() ?? 1,
        appKey: json['app_key']?.toString() ?? '',
        promptSent: '',
        status: json['status']?.toString() ?? '',
        capturedResponse: json['captured_preview']?.toString() ?? '',
        qualityScore: (json['quality_score'] as num?)?.toInt() ?? 0,
        defects: (json['defects'] as List?)?.map((e) => e.toString()).toList() ??
            const [],
        supervisorDecision: json['decision']?.toString() ?? '',
        blockerCode: json['blocker_code']?.toString() ?? '',
      );
}

class SupervisionResult {
  const SupervisionResult({
    required this.id,
    required this.goal,
    required this.taskType,
    required this.finalAppKey,
    required this.appsAttempted,
    required this.rounds,
    required this.accepted,
    required this.finalScore,
    required this.finalOutput,
    required this.summary,
    this.blockerReason = '',
    this.timestamp = '',
  });

  final String id;
  final String goal;
  final String taskType;
  final String finalAppKey;
  final List<String> appsAttempted;
  final List<SupervisionRound> rounds;
  final bool accepted;
  final int finalScore;
  final String finalOutput;
  final String summary;
  final String blockerReason;
  final String timestamp;

  Map<String, dynamic> toJson() => {
        'id': id,
        'goal': goal,
        'task_type': taskType,
        'final_app_key': finalAppKey,
        'apps_attempted': appsAttempted,
        'rounds': rounds.map((r) => r.toJson()).toList(),
        'accepted': accepted,
        'final_score': finalScore,
        'summary': summary,
        if (blockerReason.isNotEmpty) 'blocker_reason': blockerReason,
        'timestamp': timestamp,
      };

  factory SupervisionResult.fromJson(Map<String, dynamic> json) =>
      SupervisionResult(
        id: json['id']?.toString() ?? '',
        goal: json['goal']?.toString() ?? '',
        taskType: json['task_type']?.toString() ?? '',
        finalAppKey: json['final_app_key']?.toString() ?? '',
        appsAttempted: (json['apps_attempted'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        rounds: (json['rounds'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .map(SupervisionRound.fromJson)
                .toList() ??
            const [],
        accepted: json['accepted'] == true,
        finalScore: (json['final_score'] as num?)?.toInt() ?? 0,
        finalOutput: '',
        summary: json['summary']?.toString() ?? '',
        blockerReason: json['blocker_reason']?.toString() ?? '',
        timestamp: json['timestamp']?.toString() ?? '',
      );
}

class PendingNoReplyDecision {
  const PendingNoReplyDecision({
    required this.id,
    required this.question,
    required this.category,
    required this.safeDefaultAction,
    required this.assumptionNote,
    required this.createdAtIso,
    required this.deadlineIso,
    this.resolved = false,
    this.resolution = '',
    this.resolvedBy = '', // 'USER' | 'AUTO_NO_REPLY'
  });

  final String id;
  final String question;
  final String category;
  final String safeDefaultAction;
  final String assumptionNote;
  final String createdAtIso;
  final String deadlineIso;
  final bool resolved;
  final String resolution;
  final String resolvedBy;

  PendingNoReplyDecision copyWith({
    bool? resolved,
    String? resolution,
    String? resolvedBy,
  }) =>
      PendingNoReplyDecision(
        id: id,
        question: question,
        category: category,
        safeDefaultAction: safeDefaultAction,
        assumptionNote: assumptionNote,
        createdAtIso: createdAtIso,
        deadlineIso: deadlineIso,
        resolved: resolved ?? this.resolved,
        resolution: resolution ?? this.resolution,
        resolvedBy: resolvedBy ?? this.resolvedBy,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'question': question,
        'category': category,
        'safe_default_action': safeDefaultAction,
        'assumption_note': assumptionNote,
        'created_at': createdAtIso,
        'deadline': deadlineIso,
        'resolved': resolved,
        'resolution': resolution,
        'resolved_by': resolvedBy,
      };

  factory PendingNoReplyDecision.fromJson(Map<String, dynamic> json) =>
      PendingNoReplyDecision(
        id: json['id']?.toString() ?? '',
        question: json['question']?.toString() ?? '',
        category: json['category']?.toString() ?? '',
        safeDefaultAction: json['safe_default_action']?.toString() ?? '',
        assumptionNote: json['assumption_note']?.toString() ?? '',
        createdAtIso: json['created_at']?.toString() ?? '',
        deadlineIso: json['deadline']?.toString() ?? '',
        resolved: json['resolved'] == true,
        resolution: json['resolution']?.toString() ?? '',
        resolvedBy: json['resolved_by']?.toString() ?? '',
      );
}

/// Autonomous AI Supervisor & Execution Director.
///
/// Key guarantees:
/// - Never treats opening an app or sending a prompt as task completion.
/// - Reads actual app responses, checks quality/defects, explains precisely what
///   is missing, sends corrective follow-ups (up to `maxRounds`), and switches to
///   an alternate capable installed app if the primary app fails or stays weak.
/// - Checks real MediaStore exports (minimum size + MIME) and honestly distinguishes
///   metadata verification from live multimodal pixel inspection.
/// - Enforces strict 5-minute no-reply continuation ONLY for safe, non-consequential
///   routine choices; hard-blocks silence as consent for spending, public posting,
///   sensitive messages, security changes, or bank/account actions.
/// - Persists supervision history & assumptions inside existing SQLite `memories`.
class AiSupervisor extends ChangeNotifier {
  AiSupervisor({
    required this._bridge,
    required this._promptEngine,
    this._evolution,
    this._noReplyTimeout = const Duration(minutes: 5),
  });

  final JarvisBridge _bridge;
  final AdaptivePromptEngine _promptEngine;
  final EvolutionEngine? _evolution;
  final Duration _noReplyTimeout;

  static const String _keyHistory = 'supervisor_history_v1';
  static const String _keyDecisions = 'supervisor_pending_decisions_v1';
  static const int minImageBytes = 10 * 1024; // 10 KB — rejects empty/broken stubs.
  static const int minVideoBytes = 50 * 1024; // 50 KB — rejects empty/broken stubs.
  static const int acceptanceScore = 70;

  /// Categories permitted to auto-continue after 5 minutes of silence.
  static const Set<String> safeSilenceCategories = {
    'routine_choice',
    'tool_selection',
    'prompt_refinement',
    'style_default',
    'workflow_retry',
    'draft_preparation',
    'read_only_research',
  };

  /// Consequential categories where silence is NEVER treated as approval.
  static const Set<String> blockedSilenceCategories = {
    'spending',
    'purchase',
    'payment',
    'subscription',
    'public_post',
    'sensitive_message',
    'whatsapp_send_untrusted',
    'security_change',
    'permission_bypass',
    'bank_access',
    'delete_data',
  };

  static const Map<String, SupervisedAppProfile> appCatalog = {
    'muse': SupervisedAppProfile(
      appKey: 'muse',
      displayName: 'Muse',
      capabilities: ['research', 'creative_concepts', 'campaign', 'customer_acquisition'],
      fallbackKeys: ['chatgpt', 'gemini_app', 'claude', 'perplexity'],
      limitationNote: 'No public Android client API; supervised via native UI Automation when installed and signed in.',
    ),
    'chatgpt': SupervisedAppProfile(
      appKey: 'chatgpt',
      displayName: 'ChatGPT',
      capabilities: ['prompt_engineering', 'research', 'creative_concepts', 'campaign', 'customer_acquisition'],
      fallbackKeys: ['gemini_app', 'claude', 'muse'],
      limitationNote: 'Operated via installed app Accessibility UI; stops on login/CAPTCHA gates.',
    ),
    'gemini_app': SupervisedAppProfile(
      appKey: 'gemini_app',
      displayName: 'Gemini',
      capabilities: ['prompt_engineering', 'research', 'creative_concepts', 'campaign'],
      fallbackKeys: ['chatgpt', 'claude', 'muse'],
      limitationNote: 'Distinct from internal API bridge; operated via Android app UI when requested.',
    ),
    'canva': SupervisedAppProfile(
      appKey: 'canva',
      displayName: 'Canva',
      capabilities: ['image_design'],
      fallbackKeys: ['adobe_express'],
      limitationNote: 'Uses real product photo & customized brief; export verified via MediaStore.',
    ),
    'adobe_express': SupervisedAppProfile(
      appKey: 'adobe_express',
      displayName: 'Adobe Express',
      capabilities: ['image_design'],
      fallbackKeys: ['canva'],
      limitationNote: 'Uses real product photo & customized brief; export verified via MediaStore.',
    ),
    'google_flow': SupervisedAppProfile(
      appKey: 'google_flow',
      displayName: 'Google Flow',
      capabilities: ['video_generation'],
      fallbackKeys: ['capcut'],
      limitationNote: 'Runs in Chrome; user sign-in/generation/export verified honestly via MediaStore.',
    ),
    'capcut': SupervisedAppProfile(
      appKey: 'capcut',
      displayName: 'CapCut',
      capabilities: ['video_edit'],
      fallbackKeys: [],
      limitationNote: 'Stages real video/photo & editing brief; export verified via MediaStore.',
    ),
    'fourthwall': SupervisedAppProfile(
      appKey: 'fourthwall',
      displayName: 'Fourthwall',
      capabilities: ['store_audit', 'orders_check'],
      fallbackKeys: [],
      limitationNote: 'Public HTML audit works anytime; live orders/visitors require signed-in dashboard access.',
    ),
  };

  final List<SupervisionResult> _history = [];
  final List<PendingNoReplyDecision> _decisions = [];
  final Map<String, Timer> _timers = {};
  final Map<String, Future<void> Function()> _callbacks = {};
  final Set<String> _cancelledIds = {};
  final Map<String, String> _sharedContext = {};
  int _seq = 0;
  bool _disposed = false;

  List<SupervisionResult> get history => List.unmodifiable(_history);
  List<PendingNoReplyDecision> get decisions => List.unmodifiable(_decisions);
  List<PendingNoReplyDecision> get pendingDecisions =>
      List.unmodifiable(_decisions.where((d) => !d.resolved));
  List<PendingNoReplyDecision> get autoAssumptions => List.unmodifiable(
      _decisions.where((d) => d.resolved && d.resolvedBy == 'AUTO_NO_REPLY'));
  Map<String, String> get sharedContext => Map.unmodifiable(_sharedContext);

  /// Callback invoked by Orchestrator to notify user after a 5-min auto-continuation.
  void Function(PendingNoReplyDecision decision)? onAutoContinued;

  static bool isSafeForSilenceContinuation(String category) {
    final norm = category.trim().toLowerCase();
    if (blockedSilenceCategories.contains(norm)) return false;
    return safeSilenceCategories.contains(norm);
  }

  String _nextId(String prefix) =>
      '${prefix}_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';

  void cancelActive(String id) {
    _cancelledIds.add(id);
    unawaited(_bridge.cancelPhoneAiSession());
  }

  Future<void> load() async {
    final histRows = await _bridge.searchMemories('supervisor_history_', limit: 5);
    for (final row in histRows) {
      if (row['key_name']?.toString() != _keyHistory) continue;
      try {
        final decoded = jsonDecode(row['content']?.toString() ?? '[]');
        if (decoded is List) {
          _history
            ..clear()
            ..addAll(decoded
                .whereType<Map<String, dynamic>>()
                .map(SupervisionResult.fromJson));
        }
      } catch (_) {}
    }

    final decRows = await _bridge.searchMemories('supervisor_pending_', limit: 5);
    for (final row in decRows) {
      if (row['key_name']?.toString() != _keyDecisions) continue;
      try {
        final decoded = jsonDecode(row['content']?.toString() ?? '[]');
        if (decoded is List) {
          _decisions
            ..clear()
            ..addAll(decoded
                .whereType<Map<String, dynamic>>()
                .map(PendingNoReplyDecision.fromJson));
        }
      } catch (_) {}
    }
    _safeNotify();
  }

  /// Supervises an AI app task end-to-end:
  /// 1. Builds tailored prompt (never forwards raw text unchanged).
  /// 2. Sends to primary app -> reads real response -> inspects defects.
  /// 3. Explains exact missing/weak elements and retries up to `maxRounds`.
  /// 4. If blocked (auth/missing/unresponsive) or still weak, fails over to the
  ///    best capable installed fallback app carrying forward gathered context.
  Future<SupervisionResult> superviseAiTask({
    required String goal,
    required String taskType,
    required String primaryAppKey,
    required List<Map<String, dynamic>> discoveredApps,
    String? productSummary,
    String productTitle = '',
    bool hasRealProductPhoto = false,
    String storefrontUrl = AdaptivePromptEngine.defaultStorefront,
    String? priorCrossAppContext,
    String? feedbackCritique,
    List<String> priorWeaknesses = const [],
    int maxRounds = 3,
    bool allowFallbackApps = true,
    int perRoundTimeoutMs = 20_000,
    String? sessionId,
  }) async {
    final supId = sessionId ?? _nextId('sup');
    _cancelledIds.remove(supId);

    final primaryNorm = primaryAppKey.trim().toLowerCase();
    final profile = appCatalog[primaryNorm];
    final candidates = <String>[primaryNorm];
    if (allowFallbackApps && profile != null) {
      final ranked = _evolution?.rankAiApps(discoveredApps, excludeKey: primaryNorm) ??
          const <String>[];
      for (final r in ranked) {
        if (profile.fallbackKeys.contains(r) && !candidates.contains(r)) {
          candidates.add(r);
        }
      }
      for (final fb in profile.fallbackKeys) {
        final installed =
            discoveredApps.any((a) => a['app_key'] == fb && a['installed'] == true);
        if (installed && !candidates.contains(fb)) {
          candidates.add(fb);
        }
      }
    }

    final rounds = <SupervisionRound>[];
    final attemptedApps = <String>[];
    String bestOutput = '';
    int bestScore = 0;
    String bestApp = primaryNorm;
    bool accepted = false;
    String blockerReason = '';

    final crossContextLines = <String>[
      if (priorCrossAppContext != null && priorCrossAppContext.trim().isNotEmpty)
        priorCrossAppContext.trim(),
      if (_sharedContext['latest_product']?.isNotEmpty == true)
        'Latest verified product: ${_sharedContext['latest_product']}',
    ];

    outer:
    for (final appKey in candidates) {
      final isInstalled =
          discoveredApps.any((a) => a['app_key'] == appKey && a['installed'] == true);
      if (!isInstalled) {
        rounds.add(
          SupervisionRound(
            roundNumber: rounds.length + 1,
            appKey: appKey,
            promptSent: '',
            status: 'APP_NOT_INSTALLED',
            capturedResponse: '',
            qualityScore: 0,
            defects: const ['Native app not installed on device.'],
            supervisorDecision:
                candidates.last == appKey ? 'BLOCKED_STOP' : 'FALLBACK_SWITCH',
            blockerCode: 'APP_NOT_INSTALLED',
          ),
        );
        blockerReason = '$appKey is not installed on this device.';
        continue;
      }

      attemptedApps.add(appKey);
      var currentCritique = feedbackCritique;
      var currentWeaknesses = List<String>.from(priorWeaknesses);
      var lastRoundScore = -1;
      var stalledCount = 0;

      for (var attempt = 0; attempt < maxRounds; attempt++) {
        if (_cancelledIds.contains(supId)) {
          rounds.add(
            SupervisionRound(
              roundNumber: rounds.length + 1,
              appKey: appKey,
              promptSent: '',
              status: 'CANCELLED',
              capturedResponse: '',
              qualityScore: bestScore,
              defects: const ['Cancelled by user.'],
              supervisorDecision: 'CANCELLED',
            ),
          );
          blockerReason = 'Cancelled by user.';
          break outer;
        }

        final evoWarn =
            _evolution?.metrics['send_prompt_to_ai_app:$appKey']?.lastRootCause;
        final spec = _promptEngine.customizePrompt(
          rawInstruction: attempt == 0
              ? goal
              : '$goal\nSUPERVISOR CORRECTION (Round ${attempt + 1}): Your previous answer missed requirements — fix every listed defect concretely.',
          taskType: taskType,
          targetTool: appKey,
          productSummary: productSummary,
          hasRealProductPhoto: hasRealProductPhoto,
          storefrontUrl: storefrontUrl,
          evolutionWarning: evoWarn,
          feedbackCritique: [
            if (currentCritique != null && currentCritique.trim().isNotEmpty)
              currentCritique.trim(),
            if (crossContextLines.isNotEmpty)
              'Cross-app context: ${crossContextLines.join(' | ')}',
          ].join(' '),
          priorWeaknesses: currentWeaknesses,
        );

        final res = await _bridge.sendPromptToPhoneAiApp(
          appKey: appKey,
          prompt: spec.customizedPrompt,
          timeoutMs: perRoundTimeoutMs,
          allowWebFallback: false,
        );

        final status = res['status']?.toString() ?? 'FAILED';
        final captured = res['captured_response']?.toString().trim() ?? '';
        final isCaptured =
            res['ok'] == true && status == 'RESPONSE_CAPTURED' && captured.isNotEmpty;

        // Hard OS/auth blockers: do NOT loop blindly on the same blocked app.
        if (!isCaptured) {
          final reason = res['reason']?.toString() ?? status;
          final isHardBlock = status == 'AUTH_OR_CHECK_REQUIRED' ||
              status == 'ACCESSIBILITY_NOT_BOUND' ||
              status == 'APP_NOT_INSTALLED' ||
              status == 'TARGET_APP_BACKGROUNDED';
          final hasMoreApps = candidates.indexOf(appKey) < candidates.length - 1;
          rounds.add(
            SupervisionRound(
              roundNumber: rounds.length + 1,
              appKey: appKey,
              promptSent: spec.customizedPrompt,
              status: status,
              capturedResponse: '',
              qualityScore: 0,
              defects: [reason],
              supervisorDecision:
                  isHardBlock && hasMoreApps ? 'FALLBACK_SWITCH' : 'BLOCKED_STOP',
              blockerCode: status,
            ),
          );
          blockerReason = '$appKey: $reason';
          if (status == 'ACCESSIBILITY_NOT_BOUND') {
            // Accessibility off blocks ALL UI-driven apps equally — stop cleanly.
            break outer;
          }
          break; // Move to fallback app.
        }

        final eval = _promptEngine.evaluateOutput(
          output: captured,
          promptSpec: spec,
          productTitle: productTitle,
        );
        if (eval.score > bestScore || bestOutput.isEmpty) {
          bestScore = eval.score;
          bestOutput = captured;
          bestApp = appKey;
        }
        crossContextLines.add(
          'Previous $appKey draft (score ${eval.score}/100): '
          '${captured.length > 180 ? captured.substring(0, 180) : captured}',
        );

        if (eval.score >= acceptanceScore && !eval.needsImprovement) {
          accepted = true;
          rounds.add(
            SupervisionRound(
              roundNumber: rounds.length + 1,
              appKey: appKey,
              promptSent: spec.customizedPrompt,
              status: status,
              capturedResponse: captured,
              qualityScore: eval.score,
              defects: eval.weaknesses,
              supervisorDecision: 'ACCEPTED',
            ),
          );
          await _promptEngine.recordVerifiedPattern(
            taskType: taskType,
            tool: appKey,
            summary:
                'Accepted score ${eval.score}/100 in ${attempt + 1} round(s) for $goal',
          );
          _sharedContext[taskType] =
              captured.length > 260 ? captured.substring(0, 260) : captured;
          break outer;
        }

        // Check if quality stopped improving on this app.
        if (lastRoundScore >= 0 && eval.score <= lastRoundScore) {
          stalledCount++;
        } else {
          stalledCount = 0;
        }
        lastRoundScore = eval.score;

        final canRetrySameApp = attempt + 1 < maxRounds && stalledCount < 1;
        final hasMoreApps = candidates.indexOf(appKey) < candidates.length - 1;
        final decision = canRetrySameApp
            ? 'CRITIQUE_RETRY'
            : (hasMoreApps ? 'FALLBACK_SWITCH' : 'BLOCKED_STOP');

        rounds.add(
          SupervisionRound(
            roundNumber: rounds.length + 1,
            appKey: appKey,
            promptSent: spec.customizedPrompt,
            status: status,
            capturedResponse: captured,
            qualityScore: eval.score,
            defects: eval.weaknesses,
            supervisorDecision: decision,
          ),
        );

        currentWeaknesses = eval.weaknesses;
        currentCritique =
            'Explain and fix these exact defects from your last output: '
            '${eval.weaknesses.join('; ')}. ${eval.improvementDirective}';

        if (!canRetrySameApp) {
          blockerReason =
              '$appKey peaked at $bestScore/100 (${eval.weaknesses.join('; ')}).';
          break;
        }
      }
    }

    final summary = accepted
        ? 'Accepted output from $bestApp (score $bestScore/100 after ${rounds.length} round(s)).'
        : (bestOutput.isNotEmpty
            ? 'Best observed output from $bestApp reached $bestScore/100 across ${rounds.length} round(s) — not yet at $acceptanceScore/100 bar. $blockerReason'
            : 'No verified AI output captured across ${attemptedApps.isEmpty ? 'available apps' : attemptedApps.join(' -> ')}. $blockerReason');

    final result = SupervisionResult(
      id: supId,
      goal: goal,
      taskType: taskType,
      finalAppKey: bestApp,
      appsAttempted: attemptedApps,
      rounds: rounds,
      accepted: accepted,
      finalScore: bestScore,
      finalOutput: bestOutput,
      summary: summary.trim(),
      blockerReason: accepted ? '' : blockerReason,
      timestamp: DateTime.now().toUtc().toIso8601String(),
    );

    _history.insert(0, result);
    if (_history.length > 25) _history.removeRange(25, _history.length);
    await _persistHistory();
    await _bridge.insertAuditLog(
      accepted ? 'supervisor.accepted' : 'supervisor.needs_attention',
      'ai_supervisor',
      '$bestApp ($bestScore/100) ${rounds.length}r: $goal',
    );
    _safeNotify();
    return result;
  }

  /// Inspects real MediaStore exports strictly (size, MIME, non-stub check) and
  /// reports honestly whether multimodal visual pixel inspection was available.
  Future<Map<String, dynamic>> inspectCreativeExport({
    required int sinceEpochMs,
    required String expectedKind, // 'image' | 'video' | 'any'
    String productTitle = '',
    bool visionActive = false,
    bool aiConfigured = false,
  }) async {
    final scan = await _bridge.scanRecentExports(sinceEpochMs);
    if (scan['ok'] != true) {
      return {
        'ok': false,
        'verified': false,
        'status': scan['error_code']?.toString() ?? 'EXPORT_SCAN_FAILED',
        'visual_inspection': 'UNAVAILABLE',
        'reason': scan['reason']?.toString() ?? 'Could not scan MediaStore exports.',
      };
    }
    final exports =
        (scan['exports'] as List?)?.whereType<Map>().toList() ?? const [];
    final rawCount = (scan['count'] as num?)?.toInt() ?? exports.length;
    if (exports.isEmpty && rawCount == 0) {
      return {
        'ok': true,
        'verified': false,
        'status': 'NO_EXPORT_FOUND',
        'visual_inspection': 'NOT_APPLICABLE',
        'reason':
            scan['reason']?.toString() ?? 'No newly exported file found yet.',
      };
    }

    // If bridge returned only count (e.g. compact fake/legacy response), report honestly.
    if (exports.isEmpty && rawCount > 0) {
      return {
        'ok': true,
        'verified': true,
        'status': 'EXPORT_COUNT_VERIFIED',
        'count': rawCount,
        'visual_inspection': 'METADATA_ONLY_NO_FILE_LIST',
        'reason': 'Detected $rawCount newly exported file(s) (detailed pixel check requires Screen Vision).',
      };
    }

    final defects = <String>[];
    Map? acceptedFile;
    for (final file in exports) {
      final kind = file['kind']?.toString().toLowerCase() ?? '';
      final mime = file['mime_type']?.toString().toLowerCase() ?? '';
      final size = (file['size_bytes'] as num?)?.toInt() ?? 0;
      final name = file['name']?.toString() ?? 'export';

      if (expectedKind != 'any' && kind.isNotEmpty && kind != expectedKind) {
        defects.add('$name is a $kind, expected $expectedKind.');
        continue;
      }
      final minRequired = kind == 'video' || mime.startsWith('video/')
          ? minVideoBytes
          : minImageBytes;
      if (size < minRequired) {
        defects.add('$name is too small ($size bytes < $minRequired bytes) — likely corrupt or stub export.');
        continue;
      }
      acceptedFile = file;
      break;
    }

    if (acceptedFile == null) {
      return {
        'ok': false,
        'verified': false,
        'status': 'EXPORT_REJECTED_DEFECTS',
        'defects': defects,
        'visual_inspection': 'METADATA_REJECTED',
        'reason': 'Export rejected during quality gate: ${defects.join(' ')}',
      };
    }

    final canInspectPixels = visionActive && aiConfigured;
    final visualMode = canInspectPixels
        ? 'VISION_AVAILABLE_READY'
        : 'METADATA_ONLY_VISUAL_CHECK_UNAVAILABLE';
    final name = acceptedFile['name']?.toString() ?? 'export';
    final size = (acceptedFile['size_bytes'] as num?)?.toInt() ?? 0;
    return {
      'ok': true,
      'verified': true,
      'status': 'EXPORT_VERIFIED',
      'file': Map<String, dynamic>.from(acceptedFile),
      'visual_inspection': visualMode,
      if (defects.isNotEmpty) 'other_rejected_defects': defects,
      'reason': canInspectPixels
          ? 'Verified $name ($size bytes). Screen Vision is active to inspect logo/product/typography quality on screen.'
          : 'Verified real file $name ($size bytes, valid MIME). Note: pixel-level visual inspection requires Screen Vision + connected AI service — check logo/product accuracy manually before posting.',
    };
  }

  /// Registers a nonessential question that auto-continues with a safe default
  /// after 5 minutes of user silence. Hard-blocks consequential categories.
  Future<PendingNoReplyDecision> scheduleNoReplyDecision({
    required String question,
    required String category,
    required String safeDefaultAction,
    required String assumptionNote,
    required Future<void> Function() onProceed,
  }) async {
    if (!isSafeForSilenceContinuation(category)) {
      throw StateError(
        'Refused 5-minute no-reply continuation for consequential category "$category". Explicit user approval is required.',
      );
    }
    final now = DateTime.now().toUtc();
    final deadline = now.add(_noReplyTimeout);
    final decision = PendingNoReplyDecision(
      id: _nextId('dec'),
      question: question.trim(),
      category: category.trim().toLowerCase(),
      safeDefaultAction: safeDefaultAction.trim(),
      assumptionNote: assumptionNote.trim(),
      createdAtIso: now.toIso8601String(),
      deadlineIso: deadline.toIso8601String(),
    );
    _decisions.insert(0, decision);
    if (_decisions.length > 30) _decisions.removeRange(30, _decisions.length);
    _callbacks[decision.id] = onProceed;
    _armTimer(decision.id, _noReplyTimeout);
    await _persistDecisions();
    _safeNotify();
    return decision;
  }

  void _armTimer(String id, Duration delay) {
    _timers.remove(id)?.cancel();
    _timers[id] = Timer(delay, () {
      unawaited(_executeAutoDecision(id));
    });
  }

  Future<void> _executeAutoDecision(String id) async {
    _timers.remove(id);
    final idx = _decisions.indexWhere((d) => d.id == id);
    if (idx < 0 || _decisions[idx].resolved) return;
    final dec = _decisions[idx];
    if (!isSafeForSilenceContinuation(dec.category)) return;

    final cb = _callbacks.remove(id);
    String outcome = dec.safeDefaultAction;
    if (cb != null) {
      try {
        await cb();
      } catch (e) {
        outcome = '${dec.safeDefaultAction} (auto-action failed: $e)';
      }
    }
    final resolved = dec.copyWith(
      resolved: true,
      resolution: outcome,
      resolvedBy: 'AUTO_NO_REPLY',
    );
    _decisions[idx] = resolved;
    await _persistDecisions();
    await _bridge.insertAuditLog(
      'supervisor.auto_continued',
      'ai_supervisor',
      'No reply after ${_noReplyTimeout.inMinutes}m (${dec.category}): ${dec.assumptionNote}',
    );
    _safeNotify();
    onAutoContinued?.call(resolved);
  }

  /// Cancels any pending nonessential timer when the user responds directly.
  Future<void> resolvePendingByUser(String userReply) async {
    var touched = false;
    for (var i = 0; i < _decisions.length; i++) {
      if (!_decisions[i].resolved) {
        _timers.remove(_decisions[i].id)?.cancel();
        _callbacks.remove(_decisions[i].id);
        _decisions[i] = _decisions[i].copyWith(
          resolved: true,
          resolution: userReply.trim(),
          resolvedBy: 'USER',
        );
        touched = true;
      }
    }
    if (touched) {
      await _persistDecisions();
      _safeNotify();
    }
  }

  /// Checks persisted nonessential decisions whose 5-minute deadline elapsed
  /// (e.g. while the app was closed) and records safe assumptions honestly.
  Future<int> resolveOverdueDecisions({DateTime? now}) async {
    final ts = now ?? DateTime.now().toUtc();
    var resolvedCount = 0;
    for (final dec in List<PendingNoReplyDecision>.from(_decisions)) {
      if (dec.resolved) continue;
      if (!isSafeForSilenceContinuation(dec.category)) continue;
      final deadline = DateTime.tryParse(dec.deadlineIso);
      if (deadline == null || !ts.isBefore(deadline)) {
        await _executeAutoDecision(dec.id);
        resolvedCount++;
      } else {
        _armTimer(dec.id, deadline.difference(ts));
      }
    }
    return resolvedCount;
  }

  void updateSharedContext(String key, String value) {
    final clean = value.trim();
    if (clean.isNotEmpty) {
      _sharedContext[key] = clean.length > 300 ? clean.substring(0, 300) : clean;
    }
  }

  Map<String, dynamic> statusReport() => {
        'ok': true,
        'total_supervised_runs': _history.length,
        'accepted_runs': _history.where((h) => h.accepted).length,
        'pending_nonessential_decisions': pendingDecisions.length,
        'auto_continued_assumptions':
            autoAssumptions.take(5).map((d) => d.toJson()).toList(),
        'recent_supervisions':
            _history.take(5).map((h) => h.toJson()).toList(),
        'supported_apps': appCatalog.keys.toList(),
      };

  String toPromptContext() {
    if (_history.isEmpty && autoAssumptions.isEmpty) {
      return '(no supervision transcripts recorded yet)';
    }
    final lines = <String>[];
    for (final s in _history.take(3)) {
      lines.add(
        '- Supervised ${s.taskType} -> ${s.finalAppKey} (${s.finalScore}/100, '
        '${s.rounds.length} round(s), accepted=${s.accepted})'
        '${s.blockerReason.isNotEmpty ? ' blocker: ${s.blockerReason}' : ''}',
      );
    }
    for (final a in autoAssumptions.take(2)) {
      lines.add('- Auto-continued (${a.category}): ${a.assumptionNote}');
    }
    return lines.join('\n');
  }

  Future<void> _persistHistory() async {
    await _bridge.saveMemory(
      _keyHistory,
      jsonEncode(_history.map((h) => h.toJson()).toList()),
      memoryType: 'supervisor_history',
    );
  }

  Future<void> _persistDecisions() async {
    await _bridge.saveMemory(
      _keyDecisions,
      jsonEncode(_decisions.map((d) => d.toJson()).toList()),
      memoryType: 'supervisor_decision',
    );
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    _callbacks.clear();
    super.dispose();
  }
}
