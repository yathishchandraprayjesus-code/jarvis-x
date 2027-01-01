import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'adaptive_prompt_engine.dart';
import 'ai_supervisor.dart';
import 'evolution_engine.dart';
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
    this.capturedOutput = '',
    this.customizedPrompt = '',
    this.verified = false,
    this.startedAtMs,
  });

  final String id;
  final String title;
  final String targetTool;
  final List<String> dependsOn;
  final String status; // PENDING | RUNNING | VERIFIED | WAITING_USER | FAILED | CANCELLED
  final String outputSummary;
  final String capturedOutput;
  final String customizedPrompt;
  final bool verified;
  final int? startedAtMs;

  DelegationStep copyWith({
    String? status,
    String? outputSummary,
    String? capturedOutput,
    String? customizedPrompt,
    bool? verified,
    int? startedAtMs,
  }) {
    return DelegationStep(
      id: id,
      title: title,
      targetTool: targetTool,
      dependsOn: dependsOn,
      status: status ?? this.status,
      outputSummary: outputSummary ?? this.outputSummary,
      capturedOutput: capturedOutput ?? this.capturedOutput,
      customizedPrompt: customizedPrompt ?? this.customizedPrompt,
      verified: verified ?? this.verified,
      startedAtMs: startedAtMs ?? this.startedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'target_tool': targetTool,
        'depends_on': dependsOn,
        'status': status,
        'output_summary': outputSummary,
        if (capturedOutput.isNotEmpty) 'captured_output': capturedOutput,
        if (customizedPrompt.isNotEmpty) 'customized_prompt': customizedPrompt,
        'verified': verified,
        if (startedAtMs != null) 'started_at_ms': startedAtMs,
      };

  factory DelegationStep.fromJson(Map<String, dynamic> json) => DelegationStep(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        targetTool: json['target_tool']?.toString() ?? '',
        dependsOn: (json['depends_on'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        status: json['status']?.toString() ?? 'PENDING',
        outputSummary: json['output_summary']?.toString() ?? '',
        capturedOutput: json['captured_output']?.toString() ?? '',
        customizedPrompt: json['customized_prompt']?.toString() ?? '',
        verified: json['verified'] == true,
        startedAtMs: (json['started_at_ms'] as num?)?.toInt(),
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
    this.contentPack = '',
    this.storefrontUrl = '',
    this.includeVideo = false,
    this.qualityScore = 0,
    this.weaknesses = const [],
    this.productSummary = '',
    this.refinerUsed = '',
  });

  final String id;
  final String title;
  final String objective;
  final DelegationStage stage;
  final List<DelegationStep> steps;
  final String reviewSummary;
  final String errorDetail;
  final String contentPack;
  final String storefrontUrl;
  final bool includeVideo;
  final int qualityScore;
  final List<String> weaknesses;
  final String productSummary;
  final String refinerUsed;

  DelegatedWorkflow copyWith({
    DelegationStage? stage,
    List<DelegationStep>? steps,
    String? reviewSummary,
    String? errorDetail,
    String? contentPack,
    int? qualityScore,
    List<String>? weaknesses,
    String? productSummary,
    String? refinerUsed,
  }) {
    return DelegatedWorkflow(
      id: id,
      title: title,
      objective: objective,
      stage: stage ?? this.stage,
      steps: steps ?? this.steps,
      reviewSummary: reviewSummary ?? this.reviewSummary,
      errorDetail: errorDetail ?? this.errorDetail,
      contentPack: contentPack ?? this.contentPack,
      storefrontUrl: storefrontUrl,
      includeVideo: includeVideo,
      qualityScore: qualityScore ?? this.qualityScore,
      weaknesses: weaknesses ?? this.weaknesses,
      productSummary: productSummary ?? this.productSummary,
      refinerUsed: refinerUsed ?? this.refinerUsed,
    );
  }

  String toCheckpointJson() => jsonEncode({
        'stage': stage.name,
        'steps': steps.map((s) => s.toJson()).toList(),
        'review_summary': reviewSummary,
        'error_detail': errorDetail,
        if (contentPack.isNotEmpty) 'content_pack': contentPack,
        if (storefrontUrl.isNotEmpty) 'storefront_url': storefrontUrl,
        'include_video': includeVideo,
        'quality_score': qualityScore,
        if (weaknesses.isNotEmpty) 'weaknesses': weaknesses,
        if (productSummary.isNotEmpty) 'product_summary': productSummary,
        if (refinerUsed.isNotEmpty) 'refiner_used': refinerUsed,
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
      contentPack: cp['content_pack']?.toString() ?? '',
      storefrontUrl: cp['storefront_url']?.toString() ?? '',
      includeVideo: cp['include_video'] == true,
      qualityScore: (cp['quality_score'] as num?)?.toInt() ?? 0,
      weaknesses: (cp['weaknesses'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      productSummary: cp['product_summary']?.toString() ?? '',
      refinerUsed: cp['refiner_used']?.toString() ?? '',
    );
  }
}

/// Persistent autonomous multi-step delegation engine backed by overnight_queues.
///
/// Key guarantees:
/// - Concurrent independent jobs (storefront audit + AI app discovery).
/// - Avoids ripping screen focus across multiple apps during one workflow run:
///   only attempts phone-native AI capture when the native app is installed
///   (`allowWebFallback: false`), and launches at most ONE interactive creative
///   app per pass while keeping secondary apps cleanly staged in the workflow.
/// - Actually reads and stores `captured_response` from phone-native AI apps.
/// - Builds a real US/UK organic social content pack from verified storefront data.
/// - Links MediaStore export verification to close WAITING_USER creative steps.
/// - Supports cancel and retry on persisted workflows.
class DelegationEngine extends ChangeNotifier {
  DelegationEngine(this._bridge);

  final JarvisBridge _bridge;
  final List<DelegatedWorkflow> _workflows = [];
  final Set<String> _cancelledIds = {};
  bool _disposed = false;

  List<DelegatedWorkflow> get workflows => List.unmodifiable(_workflows);

  Future<void> loadPersisted() async {
    final rows = await _bridge.listOvernightQueues(limit: 20);
    _workflows
      ..clear()
      ..addAll(rows.map(DelegatedWorkflow.fromDbMap));
    _safeNotify();
  }

  Future<void> cancelWorkflow(String id) async {
    _cancelledIds.add(id);
    await _bridge.cancelPhoneAiSession();
    final idx = _workflows.indexWhere((w) => w.id == id);
    if (idx < 0) return;
    final wf = _workflows[idx];
    final updatedSteps = wf.steps
        .map((s) => s.verified ? s : s.copyWith(status: 'CANCELLED', outputSummary: 'Cancelled by user'))
        .toList();
    await _save(wf.copyWith(
      stage: DelegationStage.failed,
      steps: updatedSteps,
      reviewSummary: 'Cancelled by user.',
      errorDetail: 'Workflow cancelled.',
    ));
  }

  /// Decomposes multi-video requests (e.g. "Create three product videos, edit
  /// them, prepare captions and publish them") into tracked dependent steps
  /// without silently dropping work or restarting finished stages.
  Future<DelegatedWorkflow> runBatchVideoCampaign({
    required String objective,
    int videoCount = 3,
    String platform = 'instagram',
    String storefrontUrl = '',
    AdaptivePromptEngine? promptEngine,
  }) async {
    final count = videoCount.clamp(1, 5);
    final effectiveUrl = storefrontUrl.trim().isNotEmpty
        ? storefrontUrl.trim()
        : 'https://grace-of-lord-shop.fourthwall.com';
    final existingActive = _workflows.where((w) =>
        w.objective.toLowerCase() == objective.trim().toLowerCase() &&
        w.stage != DelegationStage.completed &&
        w.stage != DelegationStage.failed).firstOrNull;
    if (existingActive != null) {
      return existingActive;
    }

    final wfId = 'wf_batch_${DateTime.now().millisecondsSinceEpoch}';
    final steps = <DelegationStep>[
      const DelegationStep(
        id: 'audit',
        title: 'Inspect real storefront products & assets',
        targetTool: 'audit_fourthwall_storefront',
      ),
      for (var i = 1; i <= count; i++)
        DelegationStep(
          id: 'flow_video_$i',
          title: 'Video $i: Google Flow generation prompt',
          targetTool: 'open_google_flow_workflow',
          dependsOn: const ['audit'],
        ),
      DelegationStep(
        id: 'capcut_edit',
        title: 'Edit & sequence $count clip(s) in CapCut',
        targetTool: 'open_capcut_workflow',
        dependsOn: [for (var i = 1; i <= count; i++) 'flow_video_$i'],
      ),
      DelegationStep(
        id: 'captions',
        title: 'Prepare captions & hashtags (zero budget)',
        targetTool: 'generate_social_content_pack',
        dependsOn: const ['audit'],
      ),
      DelegationStep(
        id: 'publish_$platform',
        title: 'Stage on $platform (requires user approval to publish)',
        targetTool: 'open_social_post_workflow',
        dependsOn: const ['capcut_edit', 'captions'],
      ),
    ];

    var wf = DelegatedWorkflow(
      id: wfId,
      title: 'Batch Campaign ($count videos -> $platform)',
      objective: objective,
      stage: DelegationStage.planning,
      steps: steps,
      storefrontUrl: effectiveUrl,
      includeVideo: true,
    );
    await _save(wf);

    final auditRes = await _retryOnce(() => _bridge.auditFourthwallStorefront(effectiveUrl));
    final auditOk = auditRes['ok'] == true;
    final sampled = (auditRes['sampled_products'] as List?)?.whereType<Map>().toList() ?? [];
    final productSummary = sampled.isNotEmpty
        ? sampled.map((p) => '${p['title']} (${p['price'] ?? ''} ${p['currency'] ?? ''})'.trim()).join(', ')
        : 'no readable product metadata yet';
    wf = _updateStep(
      wf,
      'audit',
      status: auditOk ? 'VERIFIED' : 'FAILED',
      outputSummary: auditRes['reason']?.toString() ?? 'Audit failed.',
      verified: auditOk,
    );
    wf = wf.copyWith(productSummary: productSummary, stage: DelegationStage.working);

    final angles = ['hero close-up hook', 'lifestyle street shot', 'detail & fabric story'];
    for (var i = 1; i <= count; i++) {
      final angle = angles[(i - 1) % angles.length];
      final spec = promptEngine?.customizePrompt(
        rawInstruction: '$objective — clip $i ($angle)',
        taskType: 'video_generation',
        targetTool: 'google_flow',
        productSummary: productSummary,
        storefrontUrl: effectiveUrl,
      );
      final vp = spec?.customizedPrompt ??
          'Clip $i ($angle) for GRACE OF LORD premium Christian streetwear. Product: $productSummary. 9:16 vertical, natural daylight, US/UK audience.';
      wf = _updateStep(
        wf,
        'flow_video_$i',
        status: 'WAITING_USER',
        outputSummary: 'Staged clip $i ($angle) prompt for Google Flow — generate & export in Flow.',
        customizedPrompt: vp,
        verified: false,
      );
    }

    final pack = buildOrganicContentPack(
      sampledProducts: sampled,
      objective: objective,
      storefrontUrl: effectiveUrl,
    );
    wf = _updateStep(
      wf,
      'captions',
      status: auditOk ? 'VERIFIED' : 'WAITING_USER',
      outputSummary: 'Prepared factual US/UK caption & hashtag pack for $platform.',
      capturedOutput: pack,
      verified: auditOk,
    );
    wf = _updateStep(
      wf,
      'capcut_edit',
      status: 'PENDING',
      outputSummary: 'Waiting for Google Flow clip export(s) before opening CapCut multi-clip edit.',
      verified: false,
    );
    wf = _updateStep(
      wf,
      'publish_$platform',
      status: 'WAITING_USER',
      outputSummary: 'Public posting requires your explicit approval after CapCut export is verified.',
      verified: false,
    );

    wf = wf.copyWith(contentPack: pack);
    wf = _finalizeReview(wf);
    await _save(wf);
    return wf;
  }

  Future<DelegatedWorkflow?> retryWorkflow(
    String id, {
    AdaptivePromptEngine? promptEngine,
    EvolutionEngine? evolution,
    AiSupervisor? supervisor,
    bool usePromptRefiner = true,
  }) async {
    final existing = _workflows.where((w) => w.id == id).firstOrNull;
    if (existing == null) return null;
    _cancelledIds.remove(id);
    return runGraceOfLordMarketingWorkflow(
      storefrontUrl: existing.storefrontUrl,
      objective: existing.objective,
      includeVideo: existing.includeVideo,
      existingId: existing.id,
      promptEngine: promptEngine,
      evolution: evolution,
      supervisor: supervisor,
      usePromptRefiner: usePromptRefiner,
    );
  }

  /// Resumes the most recent unfinished or failed workflow ("Continue").
  Future<Map<String, dynamic>> continueLatestWorkflow({
    AdaptivePromptEngine? promptEngine,
    EvolutionEngine? evolution,
    AiSupervisor? supervisor,
  }) async {
    final latest = _workflows.firstOrNull;
    if (latest == null) {
      return {'ok': false, 'reason': 'No active or unfinished workflow to continue.'};
    }
    if (latest.stage == DelegationStage.completed) {
      return {'ok': true, 'status': 'ALREADY_COMPLETED', 'reason': 'Latest workflow "${latest.title}" is already completed.'};
    }
    final hasWaitingCreative = latest.steps.any(
      (s) =>
          s.status == 'WAITING_USER' &&
          (s.targetTool.contains('canva') ||
              s.targetTool.contains('adobe') ||
              s.targetTool.contains('google_flow') ||
              s.targetTool.contains('capcut')),
    );
    if (hasWaitingCreative) {
      final oldestStart = latest.steps
          .where((s) => s.startedAtMs != null)
          .map((s) => s.startedAtMs!)
          .fold<int>(DateTime.now().millisecondsSinceEpoch - 30 * 60 * 1000, (a, b) => a < b ? a : b);
      final scan = await _bridge.scanRecentExports(oldestStart);
      final count = (scan['count'] as num?)?.toInt() ?? 0;
      if (scan['ok'] == true && count > 0) {
        final closed = await completeExportSteps(
          oldestStart,
          scan['reason']?.toString() ?? 'Verified $count new export(s).',
        );
        return {
          'ok': true,
          'status': 'EXPORT_VERIFIED',
          'reason': 'Verified real export and closed $closed waiting step(s) in "${latest.title}".',
        };
      }
      return {
        'ok': false,
        'status': 'AWAITING_EXPORT',
        'reason': scan['reason']?.toString() ??
            'Still awaiting exported file from the real creative app before continuing.',
      };
    }
    final rerun = await retryWorkflow(
      latest.id,
      promptEngine: promptEngine,
      evolution: evolution,
      supervisor: supervisor,
    );
    return {
      'ok': rerun != null && rerun.stage != DelegationStage.failed,
      'status': rerun?.stage.name.toUpperCase() ?? 'FAILED',
      'reason': rerun?.reviewSummary ?? 'Could not continue workflow.',
    };
  }

  /// Improves the most recent workflow using its recorded weaknesses + user critique ("Make it better").
  Future<DelegatedWorkflow?> improveLatestWorkflow({
    String? feedback,
    required AdaptivePromptEngine promptEngine,
    EvolutionEngine? evolution,
    AiSupervisor? supervisor,
    String? fallbackStorefrontUrl,
  }) async {
    final latest = _workflows.firstOrNull;
    if (feedback != null && feedback.trim().isNotEmpty) {
      await promptEngine.recordFeedback(feedback, positive: false);
    }
    final url = (latest?.storefrontUrl.isNotEmpty == true)
        ? latest!.storefrontUrl
        : (fallbackStorefrontUrl ?? AdaptivePromptEngine.defaultStorefront);
    return runGraceOfLordMarketingWorkflow(
      storefrontUrl: url,
      objective: latest?.objective ?? 'Improve GRACE OF LORD organic USA/UK campaign',
      includeVideo: latest?.includeVideo ?? true,
      preferredCreativeTool: promptEngine.preferredDesignTool,
      existingId: latest?.id,
      promptEngine: promptEngine,
      evolution: evolution,
      supervisor: supervisor,
      feedbackCritique: feedback,
      priorWeaknesses: latest?.weaknesses ?? const [],
      usePromptRefiner: true,
    );
  }

  /// Marks matching WAITING_USER creative steps VERIFIED once MediaStore confirms a real export.
  Future<int> completeExportSteps(int sinceEpochMs, String verifiedNote) async {
    var updatedCount = 0;
    for (final wf in List<DelegatedWorkflow>.from(_workflows)) {
      if (wf.stage == DelegationStage.completed) continue;
      var touched = false;
      final newSteps = wf.steps.map((s) {
        final isCreative = s.targetTool.contains('canva') ||
            s.targetTool.contains('adobe') ||
            s.targetTool.contains('google_flow') ||
            s.targetTool.contains('capcut');
        if (isCreative &&
            s.status == 'WAITING_USER' &&
            (s.startedAtMs == null || s.startedAtMs! <= sinceEpochMs + 1000)) {
          touched = true;
          updatedCount++;
          return s.copyWith(
            status: 'VERIFIED',
            verified: true,
            outputSummary: verifiedNote,
          );
        }
        return s;
      }).toList();
      if (touched) {
        await _save(_finalizeReview(wf.copyWith(steps: newSteps)));
      }
    }
    return updatedCount;
  }

  static String buildOrganicContentPack({
    required List<Map> sampledProducts,
    required String objective,
    String aiResearchInsight = '',
    String customizedDesignPrompt = '',
    String customizedVideoPrompt = '',
    String storefrontUrl = AdaptivePromptEngine.defaultStorefront,
    int qualityScore = 0,
  }) {
    final hasReal = sampledProducts.isNotEmpty;
    final firstTitle = hasReal ? (sampledProducts.first['title']?.toString() ?? 'Featured Piece') : 'GRACE OF LORD Collection';
    final firstPrice = hasReal
        ? '${sampledProducts.first['price'] ?? ''} ${sampledProducts.first['currency'] ?? ''}'.trim()
        : 'See live store price';
    final insightBlock = aiResearchInsight.trim().isNotEmpty
        ? '\nCaptured AI research${qualityScore > 0 ? ' (quality $qualityScore/100)' : ''}:\n${aiResearchInsight.trim().substring(0, aiResearchInsight.trim().length.clamp(0, 600))}\n'
        : '\n(No external AI research response captured yet — run Muse/ChatGPT with Accessibility bound to enrich.)\n';
    final briefsBlock = <String>[
      if (customizedDesignPrompt.trim().isNotEmpty)
        '\nDesign Brief:\n${customizedDesignPrompt.trim().substring(0, customizedDesignPrompt.trim().length.clamp(0, 420))}',
      if (customizedVideoPrompt.trim().isNotEmpty)
        '\nVideo Brief:\n${customizedVideoPrompt.trim().substring(0, customizedVideoPrompt.trim().length.clamp(0, 420))}',
    ].join('\n');
    return '''
GRACE OF LORD — Organic US/UK Zero-Budget Content Pack
Store: $storefrontUrl
Objective: $objective
Featured real product: $firstTitle ($firstPrice)
Budget: ZERO (organic only — no fake reviews, traffic, or sales figures.)
$insightBlock
Instagram Reel / TikTok Hook:
"Simple daily wear with meaning — meet $firstTitle by GRACE OF LORD."

Caption Draft:
"$firstTitle ($firstPrice) — clean design made for everyday US & UK wardrobes. Browse the full collection at $storefrontUrl. #GraceOfLord #FaithStyle #MinimalApparel #UKFashion #USStyle"

YouTube Shorts / Pinterest Idea:
- 0-2s: Real product close-up photo ($firstTitle)
- 2-6s: Fabric/detail zoom + clean caption overlay
- 6-10s: Honest price & storefront link CTA
$briefsBlock
'''.trim();
  }

  Future<DelegatedWorkflow> runGraceOfLordMarketingWorkflow({
    required String storefrontUrl,
    required String objective,
    bool includeVideo = false,
    String? preferredCreativeTool, // 'canva' | 'adobe_express'
    String? existingId,
    AdaptivePromptEngine? promptEngine,
    EvolutionEngine? evolution,
    AiSupervisor? supervisor,
    String? feedbackCritique,
    List<String> priorWeaknesses = const [],
    bool usePromptRefiner = false,
  }) async {
    final effectiveUrl = storefrontUrl.trim().isNotEmpty
        ? storefrontUrl.trim()
        : AdaptivePromptEngine.defaultStorefront;
    final wfId = existingId ?? 'wf_gol_${DateTime.now().millisecondsSinceEpoch}';
    _cancelledIds.remove(wfId);
    final creativeTool = (preferredCreativeTool ?? promptEngine?.preferredDesignTool) == 'adobe_express'
        ? 'adobe_express'
        : 'canva';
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
        title: 'Capture organic US/UK ideas from Muse / AI app',
        targetTool: 'phone_native_ai',
        dependsOn: ['audit', 'discover'],
      ),
      const DelegationStep(
        id: 'content_pack',
        title: 'Build factual US/UK social content pack',
        targetTool: 'generate_social_content_pack',
        dependsOn: ['audit', 'research'],
      ),
      DelegationStep(
        id: 'design',
        title: creativeTool == 'adobe_express'
            ? 'Stage real product photo in Adobe Express'
            : 'Stage real product photo in Canva',
        targetTool: creativeTool == 'adobe_express' ? 'open_adobe_express_workflow' : 'open_canva_workflow',
        dependsOn: const ['audit', 'content_pack'],
      ),
      if (includeVideo)
        const DelegationStep(
          id: 'video',
          title: 'Queue Google Flow video brief (export separately)',
          targetTool: 'open_google_flow_workflow',
          dependsOn: ['audit', 'content_pack'],
        ),
    ];

    var wf = DelegatedWorkflow(
      id: wfId,
      title: 'GRACE OF LORD Marketing',
      objective: objective,
      stage: DelegationStage.planning,
      steps: steps,
      storefrontUrl: effectiveUrl,
      includeVideo: includeVideo,
    );
    await _save(wf);
    if (_cancelledIds.contains(wfId)) return wf;

    // Phase: Delegating — run independent storefront audit + AI app discovery concurrently.
    wf = wf.copyWith(stage: DelegationStage.delegating);
    await _save(wf);

    final auditFuture = _retryOnce(() => _bridge.auditFourthwallStorefront(effectiveUrl));
    final appsFuture = _bridge.discoverAiApps();

    final results = await Future.wait([auditFuture, appsFuture]);
    if (_cancelledIds.contains(wfId)) return wf;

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
    final installedAiCount = aiApps.where((a) => a['installed'] == true).length;
    wf = _updateStep(
      wf,
      'discover',
      status: 'VERIFIED',
      outputSummary: 'Found $installedAiCount installed AI/creative app(s).',
      verified: true,
    );
    wf = wf.copyWith(stage: DelegationStage.working);
    await _save(wf);

    final sampled = (auditRes['sampled_products'] as List?)?.whereType<Map>().toList() ?? [];
    final productSummary = sampled.isNotEmpty
        ? sampled
            .map((p) => '${p['title']} (${p['price'] ?? ''} ${p['currency'] ?? ''})'.trim())
            .join(', ')
        : 'no product metadata extracted yet';
    final firstTitle = sampled.isNotEmpty ? (sampled.first['title']?.toString() ?? '') : '';
    final imgName = sampled.isNotEmpty ? sampled.first['local_image_filename']?.toString() : null;
    wf = wf.copyWith(productSummary: productSummary);
    supervisor?.updateSharedContext('latest_product', productSummary);

    final evolutionWarn = evolution?.metrics['send_prompt_to_ai_app:muse']?.lastRootCause;

    // Customize prompts per tool via AdaptivePromptEngine (never forward raw short text blindly).
    CustomizedPrompt? researchSpec = promptEngine?.customizePrompt(
      rawInstruction: objective,
      taskType: objective.toLowerCase().contains('customer') ? 'customer_acquisition' : 'research',
      targetTool: 'muse',
      productSummary: productSummary,
      hasRealProductPhoto: imgName != null && imgName.isNotEmpty,
      storefrontUrl: effectiveUrl,
      evolutionWarning: evolutionWarn,
      feedbackCritique: feedbackCritique,
      priorWeaknesses: priorWeaknesses,
    );
    String researchPrompt = researchSpec?.customizedPrompt ??
        'Research organic US and UK customer interests and 3 authentic short-form content concepts for GRACE OF LORD. Real product(s): $productSummary. Store: $effectiveUrl. ZERO budget. No fake reviews or spam.';
    String refinerUsed = '';
    String refinedContext = '';

    // Optional prompt-engineering chain: use installed ChatGPT / Gemini native app to sharpen the prompt first.
    if (usePromptRefiner && researchSpec != null) {
      final preferredRefiner = promptEngine?.preferredPromptRefiner ?? 'chatgpt';
      final candidateRefiners = [
        if (preferredRefiner == 'chatgpt' || preferredRefiner == 'gemini_app') preferredRefiner,
        'chatgpt',
        'gemini_app',
      ];
      final installedRefiner = candidateRefiners.firstWhere(
        (key) => aiApps.any((a) => a['app_key'] == key && a['installed'] == true),
        orElse: () => '',
      );
      if (installedRefiner.isNotEmpty) {
        final refRes = await _bridge.sendPromptToPhoneAiApp(
          appKey: installedRefiner,
          prompt: researchSpec.refinerPrompt,
          timeoutMs: 18_000,
          allowWebFallback: false,
        );
        if (_cancelledIds.contains(wfId)) return wf;
        final refinedText = refRes['captured_response']?.toString().trim() ?? '';
        if (refRes['ok'] == true &&
            refRes['status'] == 'RESPONSE_CAPTURED' &&
            refinedText.length >= 25) {
          researchSpec = researchSpec.withRefinedPrompt(refinedText, installedRefiner);
          researchPrompt = researchSpec.customizedPrompt;
          refinedContext = refinedText;
          refinerUsed = installedRefiner;
        }
      }
    }
    if (refinerUsed.isNotEmpty) {
      wf = wf.copyWith(refinerUsed: refinerUsed);
    }

    // Research step: use AiSupervisor multi-round critique + failover when provided.
    var captured = '';
    var museCaptured = false;
    var researchSummary = '';
    int qualityScore = 0;
    List<String> weaknesses = const [];

    if (supervisor != null) {
      final supRes = await supervisor.superviseAiTask(
        goal: objective,
        taskType: objective.toLowerCase().contains('customer') ? 'customer_acquisition' : 'research',
        primaryAppKey: 'muse',
        discoveredApps: aiApps,
        productSummary: productSummary,
        productTitle: firstTitle,
        hasRealProductPhoto: imgName != null && imgName.isNotEmpty,
        storefrontUrl: effectiveUrl,
        priorCrossAppContext: refinedContext.isNotEmpty
            ? 'Refined brief from $refinerUsed: $refinedContext'
            : null,
        feedbackCritique: feedbackCritique,
        priorWeaknesses: priorWeaknesses,
        maxRounds: 3,
        allowFallbackApps: true,
        sessionId: 'sup_$wfId',
      );
      if (_cancelledIds.contains(wfId)) return wf;
      captured = supRes.finalOutput;
      museCaptured = supRes.finalOutput.isNotEmpty;
      qualityScore = supRes.finalScore;
      weaknesses = supRes.rounds.isNotEmpty ? supRes.rounds.last.defects : const [];
      researchSummary =
          '${supRes.summary}${refinerUsed.isNotEmpty ? ' (prompt refined via $refinerUsed)' : ''}';
      if (supRes.rounds.isNotEmpty && supRes.rounds.last.promptSent.isNotEmpty) {
        researchPrompt = supRes.rounds.last.promptSent;
      }
    } else {
      var museRes = await _bridge.sendPromptToPhoneAiApp(
        appKey: 'muse',
        prompt: researchPrompt,
        timeoutMs: 20_000,
        allowWebFallback: false,
      );
      if (_cancelledIds.contains(wfId)) return wf;

      captured = museRes['captured_response']?.toString().trim() ?? '';
      museCaptured = museRes['ok'] == true &&
          museRes['status'] == 'RESPONSE_CAPTURED' &&
          captured.isNotEmpty;

      if (museCaptured && promptEngine != null && researchSpec != null) {
        final eval = promptEngine.evaluateOutput(
          output: captured,
          promptSpec: researchSpec,
          productTitle: firstTitle,
        );
        qualityScore = eval.score;
        weaknesses = eval.weaknesses;
        if (eval.needsImprovement) {
          final retrySpec = promptEngine.customizePrompt(
            rawInstruction: objective,
            taskType: researchSpec.taskType,
            targetTool: 'muse',
            productSummary: productSummary,
            hasRealProductPhoto: imgName != null && imgName.isNotEmpty,
            storefrontUrl: effectiveUrl,
            feedbackCritique: eval.improvementDirective,
            priorWeaknesses: eval.weaknesses,
          );
          final secondRes = await _bridge.sendPromptToPhoneAiApp(
            appKey: 'muse',
            prompt: retrySpec.customizedPrompt,
            timeoutMs: 20_000,
            allowWebFallback: false,
          );
          if (_cancelledIds.contains(wfId)) return wf;
          final secondText = secondRes['captured_response']?.toString().trim() ?? '';
          if (secondRes['ok'] == true &&
              secondRes['status'] == 'RESPONSE_CAPTURED' &&
              secondText.isNotEmpty) {
            final secondEval = promptEngine.evaluateOutput(
              output: secondText,
              promptSpec: retrySpec,
              productTitle: firstTitle,
            );
            if (secondEval.score >= eval.score) {
              museRes = secondRes;
              captured = secondText;
              qualityScore = secondEval.score;
              weaknesses = secondEval.weaknesses;
              researchPrompt = retrySpec.customizedPrompt;
            }
          }
        }
        if (qualityScore >= 65) {
          await promptEngine.recordVerifiedPattern(
            taskType: researchSpec.taskType,
            tool: 'muse',
            summary: 'Score $qualityScore/100 for $productSummary${refinerUsed.isNotEmpty ? ' (refined via $refinerUsed)' : ''}',
          );
        }
      }
      researchSummary =
          '${museRes['reason'] ?? 'Muse interaction incomplete.'}'
          '${refinerUsed.isNotEmpty ? ' (prompt refined via $refinerUsed)' : ''}'
          '${qualityScore > 0 ? ' [quality $qualityScore/100]' : ''}';
    }

    wf = wf.copyWith(qualityScore: qualityScore, weaknesses: weaknesses);
    wf = _updateStep(
      wf,
      'research',
      status: museCaptured ? 'VERIFIED' : 'WAITING_USER',
      outputSummary: researchSummary,
      capturedOutput: captured,
      customizedPrompt: researchPrompt,
      verified: museCaptured,
    );
    await _save(wf);

    final designSpec = promptEngine?.customizePrompt(
      rawInstruction: objective,
      taskType: 'image_design',
      targetTool: creativeTool,
      productSummary: productSummary,
      hasRealProductPhoto: imgName != null && imgName.isNotEmpty,
      storefrontUrl: effectiveUrl,
      feedbackCritique: feedbackCritique,
      priorWeaknesses: priorWeaknesses,
    );
    final videoSpec = includeVideo
        ? promptEngine?.customizePrompt(
            rawInstruction: objective,
            taskType: 'video_generation',
            targetTool: 'google_flow',
            productSummary: productSummary,
            hasRealProductPhoto: imgName != null && imgName.isNotEmpty,
            storefrontUrl: effectiveUrl,
            feedbackCritique: feedbackCritique,
            priorWeaknesses: priorWeaknesses,
          )
        : null;

    final designBrief = designSpec?.customizedPrompt ??
        'GRACE OF LORD organic zero-budget product post. Products: $productSummary. Store: $effectiveUrl. Objective: $objective';
    final videoPrompt = videoSpec?.customizedPrompt ??
        'Showcase $productSummary for GRACE OF LORD (9:16 vertical, US/UK organic, natural daylight).';

    // Content pack step — built strictly from real product metadata + real captured AI insight.
    final pack = buildOrganicContentPack(
      sampledProducts: sampled,
      objective: objective,
      aiResearchInsight: captured,
      customizedDesignPrompt: designBrief,
      customizedVideoPrompt: includeVideo ? videoPrompt : '',
      storefrontUrl: effectiveUrl,
      qualityScore: qualityScore,
    );
    wf = _updateStep(
      wf,
      'content_pack',
      status: auditOk ? 'VERIFIED' : 'WAITING_USER',
      outputSummary: auditOk
          ? 'Generated factual US/UK zero-budget caption, hook & storyboard draft.'
          : 'Draft template prepared — verify live storefront URL for real product details.',
      capturedOutput: pack,
      verified: auditOk,
    );
    wf = wf.copyWith(contentPack: pack);
    await _save(wf);

    // Single focused creative app launch so secondary apps don't rip screen focus away.
    final designRes = creativeTool == 'adobe_express'
        ? await _bridge.launchAdobeExpressWorkflow(brief: designBrief, productImageName: imgName)
        : await _bridge.launchCanvaWorkflow(brief: designBrief, productImageName: imgName);
    final designStarted = (designRes['started_at_ms'] as num?)?.toInt();
    wf = _updateStep(
      wf,
      'design',
      status: designRes['ok'] == true ? 'WAITING_USER' : 'FAILED',
      outputSummary: designRes['reason']?.toString() ?? 'Creative app launch failed.',
      customizedPrompt: designBrief,
      verified: false,
      startedAtMs: designStarted,
    );
    await _save(wf);

    if (includeVideo) {
      // Stage customized video prompt honestly WITHOUT immediately stealing focus away from Canva/Adobe Express.
      wf = _updateStep(
        wf,
        'video',
        status: 'WAITING_USER',
        outputSummary:
            'Staged customized Google Flow prompt (after design export so apps do not fight for screen focus). Say "Create videos" or "open Google Flow" when ready.',
        customizedPrompt: videoPrompt,
        verified: false,
      );
      await _save(wf);
    }

    wf = wf.copyWith(stage: DelegationStage.reviewing);
    await _save(wf);

    final finalized = _finalizeReview(wf);
    await _save(finalized);
    return finalized;
  }

  DelegatedWorkflow _finalizeReview(DelegatedWorkflow wf) {
    final verifiedCount = wf.steps.where((s) => s.verified).length;
    final waitingCount = wf.steps.where((s) => s.status == 'WAITING_USER').length;
    final failedCount = wf.steps.where((s) => s.status == 'FAILED' || s.status == 'CANCELLED').length;
    final finalStage = failedCount == wf.steps.length
        ? DelegationStage.failed
        : (waitingCount > 0 || failedCount > 0 ? DelegationStage.working : DelegationStage.completed);

    final qualityPart = wf.qualityScore > 0 ? ' Quality: ${wf.qualityScore}/100.' : '';
    final reviewSummary =
        '$verifiedCount verified, $waitingCount awaiting your export/sign-in, $failedCount failed.$qualityPart';
    return wf.copyWith(
      stage: finalStage,
      reviewSummary: reviewSummary,
      errorDetail: failedCount > 0 ? 'Some steps need attention — see step details.' : '',
    );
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
    String? capturedOutput,
    String? customizedPrompt,
    required bool verified,
    int? startedAtMs,
  }) {
    final updated = wf.steps
        .map((s) => s.id == stepId
            ? s.copyWith(
                status: status,
                outputSummary: outputSummary,
                capturedOutput: capturedOutput,
                customizedPrompt: customizedPrompt,
                verified: verified,
                startedAtMs: startedAtMs,
              )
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
    _safeNotify();
    await _bridge.upsertOvernightQueue(
      id: wf.id,
      title: wf.title,
      objective: wf.objective,
      status: wf.stage.name.toUpperCase(),
      checkpointJson: wf.toCheckpointJson(),
    );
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
