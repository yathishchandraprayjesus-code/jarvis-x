import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'native_bridge.dart';

class CollaborationCycle {
  const CollaborationCycle({
    required this.cycleNumber,
    required this.chatgptPrompt,
    required this.chatgptGuidance,
    required this.antigravityStatus,
    this.antigravityStagedPath = '',
    this.antigravityResult = '',
    this.chatgptReview = '',
    this.approved = false,
    this.blockerReason = '',
  });

  final int cycleNumber;
  final String chatgptPrompt;
  final String chatgptGuidance;
  final String antigravityStatus; // STAGED_FOR_ANTIGRAVITY | RESULT_AVAILABLE | BLOCKED | SKIPPED
  final String antigravityStagedPath;
  final String antigravityResult;
  final String chatgptReview;
  final bool approved;
  final String blockerReason;

  Map<String, dynamic> toJson() => {
        'cycle': cycleNumber,
        if (chatgptPrompt.isNotEmpty)
          'chatgpt_prompt_preview': chatgptPrompt.length > 260
              ? chatgptPrompt.substring(0, 260)
              : chatgptPrompt,
        if (chatgptGuidance.isNotEmpty)
          'chatgpt_guidance_preview': chatgptGuidance.length > 400
              ? chatgptGuidance.substring(0, 400)
              : chatgptGuidance,
        'antigravity_status': antigravityStatus,
        if (antigravityStagedPath.isNotEmpty)
          'antigravity_staged_path': antigravityStagedPath,
        if (antigravityResult.isNotEmpty)
          'antigravity_result_preview': antigravityResult.length > 400
              ? antigravityResult.substring(0, 400)
              : antigravityResult,
        if (chatgptReview.isNotEmpty)
          'chatgpt_review_preview': chatgptReview.length > 400
              ? chatgptReview.substring(0, 400)
              : chatgptReview,
        'approved': approved,
        if (blockerReason.isNotEmpty) 'blocker_reason': blockerReason,
      };

  factory CollaborationCycle.fromJson(Map<String, dynamic> json) =>
      CollaborationCycle(
        cycleNumber: (json['cycle'] as num?)?.toInt() ?? 1,
        chatgptPrompt: json['chatgpt_prompt_preview']?.toString() ?? '',
        chatgptGuidance: json['chatgpt_guidance_preview']?.toString() ?? '',
        antigravityStatus: json['antigravity_status']?.toString() ?? '',
        antigravityStagedPath:
            json['antigravity_staged_path']?.toString() ?? '',
        antigravityResult:
            json['antigravity_result_preview']?.toString() ?? '',
        chatgptReview: json['chatgpt_review_preview']?.toString() ?? '',
        approved: json['approved'] == true,
        blockerReason: json['blocker_reason']?.toString() ?? '',
      );
}

class CollaborationSession {
  const CollaborationSession({
    required this.id,
    required this.objective,
    required this.status, // RUNNING | AWAITING_ANTIGRAVITY_RESULT | APPROVED | BLOCKED | PARTIAL
    required this.cycles,
    required this.summary,
    this.projectContext = '',
    this.latestApprovedPrompt = '',
    this.blockerReason = '',
    this.timestamp = '',
  });

  final String id;
  final String objective;
  final String status;
  final List<CollaborationCycle> cycles;
  final String summary;
  final String projectContext;
  final String latestApprovedPrompt;
  final String blockerReason;
  final String timestamp;

  Map<String, dynamic> toJson() => {
        'id': id,
        'objective': objective,
        'status': status,
        'cycles': cycles.map((c) => c.toJson()).toList(),
        'summary': summary,
        if (projectContext.isNotEmpty) 'project_context': projectContext,
        if (latestApprovedPrompt.isNotEmpty)
          'latest_approved_prompt': latestApprovedPrompt.length > 1200
              ? latestApprovedPrompt.substring(0, 1200)
              : latestApprovedPrompt,
        if (blockerReason.isNotEmpty) 'blocker_reason': blockerReason,
        'timestamp': timestamp,
      };

  factory CollaborationSession.fromJson(Map<String, dynamic> json) =>
      CollaborationSession(
        id: json['id']?.toString() ?? '',
        objective: json['objective']?.toString() ?? '',
        status: json['status']?.toString() ?? 'PARTIAL',
        cycles: (json['cycles'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .map(CollaborationCycle.fromJson)
                .toList() ??
            const [],
        summary: json['summary']?.toString() ?? '',
        projectContext: json['project_context']?.toString() ?? '',
        latestApprovedPrompt: json['latest_approved_prompt']?.toString() ?? '',
        blockerReason: json['blocker_reason']?.toString() ?? '',
        timestamp: json['timestamp']?.toString() ?? '',
      );
}

/// Structured ChatGPT <-> Google Antigravity collaboration engine.
///
/// Strict integrity guarantees:
/// - Never fabricates a ChatGPT response or claims two apps communicated if
///   they did not.
/// - Obtains real guidance from the installed ChatGPT Android app via
///   AccessibilityService (`allowWebFallback: false`).
/// - Hands off approved prompts to Google Antigravity ONLY via the authenticated
///   Windows PC Companion bridge (`stage_antigravity_task` / `read_antigravity_result`),
///   never pretending an Android Antigravity IDE exists.
/// - When Antigravity returns actual results/logs/diff, loops back to ChatGPT
///   for review & correction up to `maxCycles` until explicitly approved or blocked.
/// - Persists sessions in existing SQLite `memories` (`collab_sessions_v1`).
class CollaborationEngine extends ChangeNotifier {
  CollaborationEngine(this._bridge);

  final JarvisBridge _bridge;

  static const String _keySessions = 'collab_sessions_v1';
  final List<CollaborationSession> _sessions = [];
  int _seq = 0;
  bool _disposed = false;

  List<CollaborationSession> get sessions => List.unmodifiable(_sessions);
  CollaborationSession? get latestSession => _sessions.firstOrNull;

  String _nextId() =>
      'collab_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';

  Future<void> load() async {
    final rows = await _bridge.searchMemories('collab_sessions_', limit: 5);
    for (final row in rows) {
      if (row['key_name']?.toString() != _keySessions) continue;
      try {
        final decoded = jsonDecode(row['content']?.toString() ?? '[]');
        if (decoded is List) {
          _sessions
            ..clear()
            ..addAll(decoded
                .whereType<Map<String, dynamic>>()
                .map(CollaborationSession.fromJson));
        }
      } catch (_) {}
    }
    _safeNotify();
  }

  static bool looksApprovedByReviewer(String reviewText) {
    final low = reviewText.trim().toLowerCase();
    if (low.isEmpty) return false;
    final hasRejection = RegExp(
      r'\b(not approved|changes requested|needs fix|bug found|critical issue|regression|missing requirement)\b',
    ).hasMatch(low);
    if (hasRejection) return false;
    return RegExp(r'\b(approved|lgtm|looks good|passes all requirements|ready to ship)\b')
        .hasMatch(low);
  }

  /// Runs the 5-step ChatGPT <-> Antigravity collaboration loop honestly.
  Future<CollaborationSession> runCollaboration({
    required String objective,
    String projectContext = '',
    String errorsOrLogs = '',
    int maxCycles = 3,
    bool autoCheckResult = true,
  }) async {
    final sessionId = _nextId();
    final cycles = <CollaborationCycle>[];
    String latestPrompt = '';
    String finalStatus = 'PARTIAL';
    String blocker = '';
    String summary = '';

    for (var cycleNum = 1; cycleNum <= maxCycles.clamp(1, 3); cycleNum++) {
      // STEP 1 — Ask ChatGPT for analysis & precise Antigravity implementation prompt.
      final guidancePrompt = cycleNum == 1
          ? _buildInitialGuidancePrompt(objective, projectContext, errorsOrLogs)
          : _buildCorrectionPrompt(objective, cycles.last);

      final chatGptRes = await _bridge.sendPromptToPhoneAiApp(
        appKey: 'chatgpt',
        prompt: guidancePrompt,
        timeoutMs: 28_000,
        allowWebFallback: false,
      );
      final chatCaptured = chatGptRes['captured_response']?.toString().trim() ?? '';
      final chatOk = chatGptRes['ok'] == true &&
          chatGptRes['status'] == 'RESPONSE_CAPTURED' &&
          chatCaptured.isNotEmpty;

      if (!chatOk) {
        blocker =
            'ChatGPT unavailable (${chatGptRes['status'] ?? 'ERROR'}): ${chatGptRes['reason'] ?? 'Could not capture ChatGPT response.'}';
        finalStatus = 'BLOCKED';
        summary =
            'Stopped at Step 1 (ChatGPT guidance) — no response fabricated. $blocker';
        cycles.add(
          CollaborationCycle(
            cycleNumber: cycleNum,
            chatgptPrompt: guidancePrompt,
            chatgptGuidance: '',
            antigravityStatus: 'SKIPPED',
            blockerReason: blocker,
          ),
        );
        break;
      }

      latestPrompt = chatCaptured;

      // STEP 2 — Stage approved prompt for Antigravity via authenticated Windows PC Companion.
      final stageRes = await _bridge.pcCommand(
        action: 'stage_antigravity_task',
        args: {
          'task_id': '${sessionId}_c$cycleNum',
          'objective': objective,
          'prompt': chatCaptured,
          'context': projectContext,
        },
      );

      if (stageRes['ok'] != true) {
        blocker =
            'PC Companion handoff unavailable (${stageRes['status'] ?? 'PC_ERROR'}): ${stageRes['reason'] ?? 'Configure Windows PC Companion in Settings.'}';
        finalStatus = 'BLOCKED';
        summary =
            'Got real guidance from ChatGPT (Cycle $cycleNum), but could not reach Windows PC Companion to stage for Antigravity. $blocker';
        cycles.add(
          CollaborationCycle(
            cycleNumber: cycleNum,
            chatgptPrompt: guidancePrompt,
            chatgptGuidance: chatCaptured,
            antigravityStatus: 'BLOCKED',
            blockerReason: blocker,
          ),
        );
        break;
      }

      final stagedPath = stageRes['prompt_path']?.toString() ?? '';

      // Check whether Antigravity has already written an actual result file on PC.
      String actualResult = '';
      String agStatus = stageRes['status']?.toString() ?? 'STAGED_FOR_ANTIGRAVITY';
      if (autoCheckResult) {
        final readRes = await _bridge.pcCommand(
          action: 'read_antigravity_result',
          args: {'task_id': '${sessionId}_c$cycleNum'},
        );
        if (readRes['ok'] == true &&
            readRes['status'] == 'RESULT_AVAILABLE' &&
            (readRes['result']?.toString().trim().isNotEmpty == true)) {
          actualResult = readRes['result'].toString().trim();
          agStatus = 'RESULT_AVAILABLE';
        }
      }

      if (actualResult.isEmpty) {
        finalStatus = 'AWAITING_ANTIGRAVITY_RESULT';
        blocker =
            'Prompt staged at $stagedPath — run in Antigravity on Windows and write result.md to continue Step 3 review.';
        summary =
            'Cycle $cycleNum: received real ChatGPT prompt and staged for Antigravity on PC ($stagedPath). Waiting for actual execution result before sending back to ChatGPT.';
        cycles.add(
          CollaborationCycle(
            cycleNumber: cycleNum,
            chatgptPrompt: guidancePrompt,
            chatgptGuidance: chatCaptured,
            antigravityStatus: agStatus,
            antigravityStagedPath: stagedPath,
            blockerReason: blocker,
          ),
        );
        break;
      }

      // STEP 3 — Send actual Antigravity result back to ChatGPT for independent review.
      final reviewPrompt =
          _buildReviewPrompt(objective, chatCaptured, actualResult);
      final reviewRes = await _bridge.sendPromptToPhoneAiApp(
        appKey: 'chatgpt',
        prompt: reviewPrompt,
        timeoutMs: 28_000,
        allowWebFallback: false,
      );
      final reviewText = reviewRes['captured_response']?.toString().trim() ?? '';
      final reviewOk = reviewRes['ok'] == true &&
          reviewRes['status'] == 'RESPONSE_CAPTURED' &&
          reviewText.isNotEmpty;

      if (!reviewOk) {
        finalStatus = 'PARTIAL';
        blocker =
            'Antigravity result received, but ChatGPT review failed (${reviewRes['status'] ?? 'ERROR'}).';
        summary = blocker;
        cycles.add(
          CollaborationCycle(
            cycleNumber: cycleNum,
            chatgptPrompt: guidancePrompt,
            chatgptGuidance: chatCaptured,
            antigravityStatus: agStatus,
            antigravityStagedPath: stagedPath,
            antigravityResult: actualResult,
            blockerReason: blocker,
          ),
        );
        break;
      }

      final approved = looksApprovedByReviewer(reviewText);
      cycles.add(
        CollaborationCycle(
          cycleNumber: cycleNum,
          chatgptPrompt: guidancePrompt,
          chatgptGuidance: chatCaptured,
          antigravityStatus: agStatus,
          antigravityStagedPath: stagedPath,
          antigravityResult: actualResult,
          chatgptReview: reviewText,
          approved: approved,
        ),
      );

      if (approved) {
        finalStatus = 'APPROVED';
        summary =
            'Collaboration approved by ChatGPT after $cycleNum cycle(s) with real Antigravity execution evidence.';
        break;
      }
      finalStatus = 'PARTIAL';
      summary =
          'Completed $cycleNum review cycle(s); ChatGPT requested further improvements.';
    }

    final session = CollaborationSession(
      id: sessionId,
      objective: objective,
      status: finalStatus,
      cycles: cycles,
      summary: summary,
      projectContext: projectContext,
      latestApprovedPrompt: latestPrompt,
      blockerReason: blocker,
      timestamp: DateTime.now().toUtc().toIso8601String(),
    );
    await _save(session);
    return session;
  }

  /// Sends a standalone prompt directly to the paired PC Antigravity staging queue.
  Future<Map<String, dynamic>> stageLatestForAntigravity({
    required String prompt,
    String objective = 'Execute approved prompt in Antigravity',
    String context = '',
  }) async {
    final taskId = _nextId();
    final res = await _bridge.pcCommand(
      action: 'stage_antigravity_task',
      args: {
        'task_id': taskId,
        'objective': objective,
        'prompt': prompt,
        'context': context,
      },
    );
    await _bridge.insertAuditLog(
      'collab.stage_antigravity',
      'collaboration_engine',
      res['status']?.toString() ?? (res['ok'] == true ? 'STAGED' : 'FAILED'),
    );
    return res;
  }

  /// Sends Antigravity's actual execution evidence back to ChatGPT to complete Step 3.
  Future<CollaborationSession?> submitAntigravityResultForReview({
    required String sessionId,
    required String actualResult,
  }) async {
    final idx = _sessions.indexWhere((s) => s.id == sessionId);
    if (idx < 0) return null;
    final existing = _sessions[idx];
    final reviewPrompt = _buildReviewPrompt(
      existing.objective,
      existing.latestApprovedPrompt,
      actualResult,
    );
    final reviewRes = await _bridge.sendPromptToPhoneAiApp(
      appKey: 'chatgpt',
      prompt: reviewPrompt,
      timeoutMs: 28_000,
      allowWebFallback: false,
    );
    final reviewText = reviewRes['captured_response']?.toString().trim() ?? '';
    final reviewOk = reviewRes['ok'] == true &&
        reviewRes['status'] == 'RESPONSE_CAPTURED' &&
        reviewText.isNotEmpty;
    final approved = reviewOk && looksApprovedByReviewer(reviewText);

    final updatedCycles = List<CollaborationCycle>.from(existing.cycles);
    final last = updatedCycles.isNotEmpty ? updatedCycles.removeLast() : null;
    updatedCycles.add(
      CollaborationCycle(
        cycleNumber: last?.cycleNumber ?? 1,
        chatgptPrompt: last?.chatgptPrompt ?? '',
        chatgptGuidance: last?.chatgptGuidance ?? existing.latestApprovedPrompt,
        antigravityStatus: 'RESULT_AVAILABLE',
        antigravityStagedPath: last?.antigravityStagedPath ?? '',
        antigravityResult: actualResult,
        chatgptReview: reviewOk ? reviewText : '',
        approved: approved,
        blockerReason: reviewOk ? '' : (reviewRes['reason']?.toString() ?? 'Review capture failed.'),
      ),
    );
    final updated = CollaborationSession(
      id: existing.id,
      objective: existing.objective,
      status: !reviewOk ? 'PARTIAL' : (approved ? 'APPROVED' : 'PARTIAL'),
      cycles: updatedCycles,
      summary: !reviewOk
          ? 'Could not capture ChatGPT review response.'
          : (approved
              ? 'ChatGPT reviewed actual Antigravity evidence and APPROVED.'
              : 'ChatGPT reviewed actual evidence and requested follow-up fixes.'),
      projectContext: existing.projectContext,
      latestApprovedPrompt: reviewOk ? reviewText : existing.latestApprovedPrompt,
      blockerReason: reviewOk ? '' : (reviewRes['reason']?.toString() ?? ''),
      timestamp: DateTime.now().toUtc().toIso8601String(),
    );
    await _save(updated);
    return updated;
  }

  String _buildInitialGuidancePrompt(
    String objective,
    String projectContext,
    String errorsOrLogs,
  ) =>
      [
        'You are the senior technical architect collaborating with Google Antigravity on JARVIS X.',
        'OBJECTIVE: $objective',
        if (projectContext.trim().isNotEmpty) 'PROJECT CONTEXT: ${projectContext.trim()}',
        if (errorsOrLogs.trim().isNotEmpty) 'ERRORS / LOGS: ${errorsOrLogs.trim()}',
        'CONSTRAINTS: Preserve existing DB, user data, signing credentials, and working Gemini API. Zero paid services/spending. No fake implementations.',
        'TASK: Analyze the real root cause and output ONE precise, step-by-step implementation prompt ready to hand to Google Antigravity, including verification tests.',
      ].join('\n');

  String _buildReviewPrompt(
    String objective,
    String priorPrompt,
    String actualResult,
  ) =>
      [
        'Review Google Antigravity\'s ACTUAL execution results against the objective and constraints.',
        'OBJECTIVE: $objective',
        'PRIOR PROMPT: ${priorPrompt.length > 500 ? priorPrompt.substring(0, 500) : priorPrompt}',
        'ACTUAL ANTIGRAVITY RESULT & EVIDENCE:\n${actualResult.length > 1200 ? actualResult.substring(0, 1200) : actualResult}',
        'TASK: Identify any bugs, missing requirements, regressions, or architectural weaknesses. If everything passes with verified evidence, start with "APPROVED". Otherwise give ONE corrected implementation prompt for Antigravity.',
      ].join('\n');

  String _buildCorrectionPrompt(String objective, CollaborationCycle last) => [
        'Continue the ChatGPT <-> Antigravity review loop for: $objective',
        'LAST REVIEW FINDINGS: ${last.chatgptReview.isNotEmpty ? last.chatgptReview : last.blockerReason}',
        'Produce the updated, minimal, verified implementation prompt for Google Antigravity fixing every open defect.',
      ].join('\n');

  Future<void> _save(CollaborationSession session) async {
    _sessions.removeWhere((s) => s.id == session.id);
    _sessions.insert(0, session);
    if (_sessions.length > 15) _sessions.removeRange(15, _sessions.length);
    await _bridge.saveMemory(
      _keySessions,
      jsonEncode(_sessions.map((s) => s.toJson()).toList()),
      memoryType: 'collaboration_session',
    );
    await _bridge.insertAuditLog(
      'collab.${session.status.toLowerCase()}',
      'collaboration_engine',
      session.summary,
    );
    _safeNotify();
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
