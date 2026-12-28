import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'native_bridge.dart';

enum DelegationStage {
  planning,
  delegating,
  working,
  reviewing,
  completed,
  failed,
}

extension DelegationStageLabel on DelegationStage {
  String get label => switch (this) {
        DelegationStage.planning => 'Planning',
        DelegationStage.delegating => 'Delegating',
        DelegationStage.working => 'Working',
        DelegationStage.reviewing => 'Reviewing',
        DelegationStage.completed => 'Completed',
        DelegationStage.failed => 'Failed',
      };

  static DelegationStage fromWire(String? raw) {
    final lower = (raw ?? '').toLowerCase();
    for (final s in DelegationStage.values) {
      if (s.name == lower) return s;
    }
    return DelegationStage.planning;
  }
}

class DelegationStep {
  const DelegationStep({
    required this.id,
    required this.title,
    required this.targetTool,
    this.dependsOn = const [],
    this.status = 'PENDING',
    this.outputSummary = '',
    this.verified = false,
  });

  final String id;
  final String title;
  final String targetTool;
  final List<String> dependsOn;
  final String status; // PENDING | RUNNING | VERIFIED | WAITING_USER | FAILED
  final String outputSummary;
  final bool verified;

  DelegationStep copyWith({
    String? status,
    String? outputSummary,
    bool? verified,
  }) {
    return DelegationStep(
      id: id,
      title: title,
      targetTool: targetTool,
      dependsOn: dependsOn,
      status: status ?? this.status,
      outputSummary: outputSummary ?? this.outputSummary,
      verified: verified ?? this.verified,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'target_tool': targetTool,
        'depends_on': dependsOn,
        'status': status,
        'output_summary': outputSummary,
        'verified': verified,
      };

  factory DelegationStep.fromJson(Map<String, dynamic> json) => DelegationStep(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        targetTool: json['target_tool']?.toString() ?? '',
        dependsOn: (json['depends_on'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        status: json['status']?.toString() ?? 'PENDING',
        outputSummary: json['output_summary']?.toString() ?? '',
        verified: json['verified'] == true,
      );
}

class DelegatedWorkflow {
  const DelegatedWorkflow({
    required this.id,
    required this.title,
    required this.objective,
    required this.stage,
    required this.steps,
    this.reviewSummary = '',
    this.errorDetail = '',
  });

  final String id;
  final String title;
  final String objective;
  final DelegationStage stage;
  final List<DelegationStep> steps;
  final String reviewSummary;
  final String errorDetail;

  DelegatedWorkflow copyWith({
    DelegationStage? stage,
    List<DelegationStep>? steps,
    String? reviewSummary,
    String? errorDetail,
  }) {
    return DelegatedWorkflow(
      id: id,
      title: title,
      objective: objective,
      stage: stage ?? this.stage,
      steps: steps ?? this.steps,
      reviewSummary: reviewSummary ?? this.reviewSummary,
      errorDetail: errorDetail ?? this.errorDetail,
    );
  }

  String toCheckpointJson() => jsonEncode({
        'stage': stage.name,
        'steps': steps.map((s) => s.toJson()).toList(),
        'review_summary': reviewSummary,
        'error_detail': errorDetail,
      });

  factory DelegatedWorkflow.fromDbMap(Map<String, dynamic> map) {
    Map<String, dynamic> cp = {};
    try {
      final decoded = jsonDecode(map['checkpoint_json']?.toString() ?? '{}');
      if (decoded is Map<String, dynamic>) cp = decoded;
    } catch (_) {}
    final rawSteps = (cp['steps'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
    return DelegatedWorkflow(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? 'Workflow',
      objective: map['objective']?.toString() ?? '',
      stage: DelegationStageLabel.fromWire(cp['stage']?.toString() ?? map['status']?.toString()),
      steps: rawSteps.map(DelegationStep.fromJson).toList(),
      reviewSummary: cp['review_summary']?.toString() ?? '',
      errorDetail: cp['error_detail']?.toString() ?? '',
    );
  }
}

/// Persistent autonomous multi-step delegation engine backed by overnight_queues.
///
/// Never fabricates external AI replies, product stats, or completed video exports:
/// every step marks VERIFIED only when a real tool response or file confirms it,
/// otherwise WAITING_USER or FAILED with exact reason.
class DelegationEngine extends ChangeNotifier {
  DelegationEngine(this._bridge);

  final JarvisBridge _bridge;
  final List<DelegatedWorkflow> _workflows = [];

  List<DelegatedWorkflow> get workflows => List.unmodifiable(_workflows);

  Future<void> loadPersisted() async {
    final rows = await _bridge.listOvernightQueues(limit: 20);
    _workflows
      ..clear()
      ..addAll(rows.map(DelegatedWorkflow.fromDbMap));
    notifyListeners();
  }

  Future<DelegatedWorkflow> runGraceOfLordMarketingWorkflow({
    required String storefrontUrl,
    required String objective,
    bool includeVideo = false,
  }) async {
    final wfId = 'wf_gol_${DateTime.now().millisecondsSinceEpoch}';
    final steps = <DelegationStep>[
      const DelegationStep(
        id: 'audit',
        title: 'Inspect actual Fourthwall storefront',
        targetTool: 'audit_fourthwall_storefront',
      ),
      const DelegationStep(
        id: 'discover',
        title: 'Discover installed AI & creative apps',
        targetTool: 'discover_ai_apps',
      ),
      const DelegationStep(
        id: 'research',
        title: 'Ask Muse (if accessible) for US/UK audience ideas',
        targetTool: 'phone_native_ai',
        dependsOn: ['audit', 'discover'],
      ),
      const DelegationStep(
        id: 'design',
        title: 'Stage real product photo in Canva',
        targetTool: 'open_canva_workflow',
        dependsOn: ['audit'],
      ),
      if (includeVideo)
        const DelegationStep(
          id: 'video',
          title: 'Stage video prompt in Google Flow',
          targetTool: 'open_google_flow_workflow',
          dependsOn: ['audit'],
        ),
    ];

    var wf = DelegatedWorkflow(
      id: wfId,
      title: 'GRACE OF LORD Marketing',
      objective: objective,
      stage: DelegationStage.planning,
      steps: steps,
    );
    await _save(wf);

    // Phase: Delegating — run independent discovery + storefront audit concurrently.
    wf = wf.copyWith(stage: DelegationStage.delegating);
    await _save(wf);

    final auditFuture = storefrontUrl.trim().isEmpty
        ? Future.value(<String, dynamic>{
            'ok': false,
            'reason': 'No storefront URL saved yet. Add your HTTPS Fourthwall URL in Business Workspace.',
          })
        : _retryOnce(() => _bridge.auditFourthwallStorefront(storefrontUrl));
    final appsFuture = _bridge.discoverAiApps();

    final results = await Future.wait([auditFuture, appsFuture]);
    final auditRes = results[0] as Map<String, dynamic>;
    final aiApps = results[1] as List<Map<String, dynamic>>;

    final auditOk = auditRes['ok'] == true;
    wf = _updateStep(
      wf,
      'audit',
      status: auditOk ? 'VERIFIED' : 'FAILED',
      outputSummary: auditRes['reason']?.toString() ?? 'Storefront check failed.',
      verified: auditOk,
    );
    wf = _updateStep(
      wf,
      'discover',
      status: 'VERIFIED',
      outputSummary: 'Found ${aiApps.where((a) => a['installed'] == true).length} installed AI/creative app(s).',
      verified: true,
    );
    wf = wf.copyWith(stage: DelegationStage.working);
    await _save(wf);

    // Build honest context strictly from real storefront output.
    final sampled = (auditRes['sampled_products'] as List?)?.whereType<Map>().toList() ?? [];
    final productSummary = sampled.isNotEmpty
        ? sampled
            .map((p) => '${p['title']} (${p['price'] ?? ''} ${p['currency'] ?? ''})'.trim())
            .join(', ')
        : 'no product metadata extracted yet';
    final imgName = sampled.isNotEmpty ? sampled.first['local_image_filename']?.toString() : null;

    // Step: Research via phone-native Muse if Accessibility is active (never fabricates response).
    final musePrompt =
        'Research organic US and UK customer interests and 3 authentic short-form content concepts for GRACE OF LORD. Real product(s): $productSummary. No fake reviews or spam.';
    final museRes = await _bridge.sendPromptToPhoneAiApp(
      appKey: 'muse',
      prompt: musePrompt,
      timeoutMs: 20_000,
    );
    final museCaptured = museRes['ok'] == true && museRes['status'] == 'RESPONSE_CAPTURED';
    wf = _updateStep(
      wf,
      'research',
      status: museCaptured ? 'VERIFIED' : 'WAITING_USER',
      outputSummary: museRes['reason']?.toString() ?? 'Muse interaction incomplete.',
      verified: museCaptured,
    );
    await _save(wf);

    // Step: Stage real product photo in Canva (never substitutes internal generator).
    final canvaBrief = 'GRACE OF LORD organic product post. Products: $productSummary. Objective: $objective';
    final canvaRes = await _bridge.launchCanvaWorkflow(brief: canvaBrief, productImageName: imgName);
    wf = _updateStep(
      wf,
      'design',
      status: canvaRes['ok'] == true ? 'WAITING_USER' : 'FAILED',
      outputSummary: canvaRes['reason']?.toString() ?? 'Canva launch failed.',
      verified: false, // Export not yet verified until MediaStore confirms it.
    );
    await _save(wf);

    if (includeVideo) {
      final flowRes = await _bridge.launchGoogleFlowWorkflow(
        prompt: 'Create a calm cinematic showcase video for GRACE OF LORD featuring: $productSummary.',
      );
      wf = _updateStep(
        wf,
        'video',
        status: flowRes['ok'] == true ? 'WAITING_USER' : 'FAILED',
        outputSummary: flowRes['reason']?.toString() ?? 'Google Flow launch failed.',
        verified: false,
      );
      await _save(wf);
    }

    // Phase: Reviewing — strict truth check (never claim complete while exports/auth remain).
    wf = wf.copyWith(stage: DelegationStage.reviewing);
    await _save(wf);

    final verifiedCount = wf.steps.where((s) => s.verified).length;
    final waitingCount = wf.steps.where((s) => s.status == 'WAITING_USER').length;
    final failedCount = wf.steps.where((s) => s.status == 'FAILED').length;
    final finalStage = failedCount == wf.steps.length
        ? DelegationStage.failed
        : (waitingCount > 0 || failedCount > 0 ? DelegationStage.working : DelegationStage.completed);

    final reviewSummary =
        '$verifiedCount verified, $waitingCount awaiting your export/sign-in, $failedCount failed.';
    wf = wf.copyWith(
      stage: finalStage,
      reviewSummary: reviewSummary,
      errorDetail: failedCount > 0 ? 'Some steps need attention — see step details.' : '',
    );
    await _save(wf);
    return wf;
  }

  Future<Map<String, dynamic>> _retryOnce(Future<Map<String, dynamic>> Function() fn) async {
    final first = await fn();
    if (first['ok'] == true) return first;
    return fn();
  }

  DelegatedWorkflow _updateStep(
    DelegatedWorkflow wf,
    String stepId, {
    required String status,
    required String outputSummary,
    required bool verified,
  }) {
    final updated = wf.steps
        .map((s) => s.id == stepId
            ? s.copyWith(status: status, outputSummary: outputSummary, verified: verified)
            : s)
        .toList();
    return wf.copyWith(steps: updated);
  }

  Future<void> _save(DelegatedWorkflow wf) async {
    final idx = _workflows.indexWhere((w) => w.id == wf.id);
    if (idx >= 0) {
      _workflows[idx] = wf;
    } else {
      _workflows.insert(0, wf);
    }
    notifyListeners();
    await _bridge.upsertOvernightQueue(
      id: wf.id,
      title: wf.title,
      objective: wf.objective,
      status: wf.stage.name.toUpperCase(),
      checkpointJson: wf.toCheckpointJson(),
    );
  }
}
