import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'native_bridge.dart';

/// Editable, inspectable preference observation learned from real user feedback.
/// Never fabricated — every entry records its actual `source`.
class PreferenceObservation {
  const PreferenceObservation({
    required this.id,
    required this.category, // 'style' | 'verbosity' | 'tool' | 'quality' | 'workflow' | 'feedback'
    required this.value,
    required this.source, // 'user_feedback' | 'user_edit' | 'verified_outcome'
    required this.updatedAt,
    this.positive = true,
  });

  final String id;
  final String category;
  final String value;
  final String source;
  final String updatedAt;
  final bool positive;

  Map<String, dynamic> toJson() => {
        'id': id,
        'category': category,
        'value': value,
        'source': source,
        'updated_at': updatedAt,
        'positive': positive,
      };

  factory PreferenceObservation.fromJson(Map<String, dynamic> json) =>
      PreferenceObservation(
        id: json['id']?.toString() ?? '',
        category: json['category']?.toString() ?? 'feedback',
        value: json['value']?.toString() ?? '',
        source: json['source']?.toString() ?? 'user_feedback',
        updatedAt: json['updated_at']?.toString() ?? '',
        positive: json['positive'] != false,
      );
}

class CustomizedPrompt {
  const CustomizedPrompt({
    required this.originalInstruction,
    required this.taskType,
    required this.targetTool,
    required this.customizedPrompt,
    required this.refinerPrompt,
    required this.strategySummary,
    required this.qualityCriteria,
    this.refinedByApp,
  });

  final String originalInstruction;
  final String taskType;
  final String targetTool;
  final String customizedPrompt;
  final String refinerPrompt;
  final String strategySummary;
  final List<String> qualityCriteria;
  final String? refinedByApp;

  CustomizedPrompt withRefinedPrompt(String improved, String appKey) =>
      CustomizedPrompt(
        originalInstruction: originalInstruction,
        taskType: taskType,
        targetTool: targetTool,
        customizedPrompt: improved.trim(),
        refinerPrompt: refinerPrompt,
        strategySummary: '$strategySummary (refined by $appKey)',
        qualityCriteria: qualityCriteria,
        refinedByApp: appKey,
      );

  Map<String, dynamic> toJson() => {
        'original_instruction': originalInstruction,
        'task_type': taskType,
        'target_tool': targetTool,
        'customized_prompt': customizedPrompt,
        'strategy_summary': strategySummary,
        'quality_criteria': qualityCriteria,
        if (refinedByApp != null) 'refined_by_app': refinedByApp,
      };
}

class PromptQualityEvaluation {
  const PromptQualityEvaluation({
    required this.score,
    required this.weaknesses,
    required this.needsImprovement,
    required this.improvementDirective,
  });

  final int score; // 0..100
  final List<String> weaknesses;
  final bool needsImprovement;
  final String improvementDirective;

  Map<String, dynamic> toJson() => {
        'score': score,
        'weaknesses': weaknesses,
        'needs_improvement': needsImprovement,
        'improvement_directive': improvementDirective,
      };
}

/// Adaptive Prompt Engine, Task Customization & Personal Preference Learning.
///
/// Key guarantees:
/// - Never blindly forwards raw short user commands to external AI/creative apps.
/// - Customizes prompts per target tool (ChatGPT, Gemini, Muse, Canva,
///   Google Flow, CapCut, Adobe Express) using real product data, zero-budget
///   organic US/UK rules, learned user preferences, and EvolutionEngine pitfalls.
/// - Evaluates real captured outputs honestly and generates targeted refinement
///   directives when quality is weak.
/// - Persists preferences & verified prompt patterns in existing SQLite `memories`
///   with full inspect, edit, and delete support (never fabricates personal facts).
class AdaptivePromptEngine extends ChangeNotifier {
  AdaptivePromptEngine(this._bridge);

  final JarvisBridge _bridge;

  static const String _keyPrefs = 'user_preferences_v1';
  static const String _keyPatterns = 'verified_prompt_patterns_v1';
  static const String defaultBrand = 'GRACE OF LORD';
  static const String defaultStorefront =
      'https://grace-of-lord-shop.fourthwall.com';

  String communicationVerbosity = 'concise'; // concise | balanced | detailed
  String preferredStyle = ''; // Learned only from explicit feedback/edits.
  String preferredDesignTool = 'canva'; // canva | adobe_express
  String preferredPromptRefiner = 'chatgpt'; // chatgpt | gemini_app | local
  String preferredVideoTool = 'google_flow'; // google_flow | capcut
  String reportPhoneNumber = ''; // Optional user-configured number (ACTION_DIAL).
  bool proactiveVoiceReports = true;
  final List<PreferenceObservation> _observations = [];
  final Map<String, String> _verifiedPatterns = {};
  int _seq = 0;
  bool _disposed = false;

  List<PreferenceObservation> get observations => List.unmodifiable(_observations);
  Map<String, String> get verifiedPatterns => Map.unmodifiable(_verifiedPatterns);

  String _nextId(String prefix) =>
      '${prefix}_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';

  Future<void> load() async {
    final rows = await _bridge.searchMemories('user_preferences_', limit: 5);
    final patternRows =
        await _bridge.searchMemories('verified_prompt_patterns_', limit: 5);
    for (final row in rows) {
      if (row['key_name']?.toString() != _keyPrefs) continue;
      try {
        final decoded = jsonDecode(row['content']?.toString() ?? '{}');
        if (decoded is Map<String, dynamic>) {
          communicationVerbosity =
              decoded['communication_verbosity']?.toString() ?? 'concise';
          preferredStyle = decoded['preferred_style']?.toString() ?? '';
          preferredDesignTool =
              decoded['preferred_design_tool']?.toString() ?? 'canva';
          preferredPromptRefiner =
              decoded['preferred_prompt_refiner']?.toString() ?? 'chatgpt';
          preferredVideoTool =
              decoded['preferred_video_tool']?.toString() ?? 'google_flow';
          reportPhoneNumber =
              decoded['report_phone_number']?.toString() ?? '';
          proactiveVoiceReports = decoded['proactive_voice_reports'] != false;
          _observations.clear();
          final rawObs = decoded['observations'];
          if (rawObs is List) {
            for (final item in rawObs.whereType<Map<String, dynamic>>()) {
              _observations.add(PreferenceObservation.fromJson(item));
            }
          }
        }
      } catch (_) {}
    }
    for (final row in patternRows) {
      if (row['key_name']?.toString() != _keyPatterns) continue;
      try {
        final decoded = jsonDecode(row['content']?.toString() ?? '{}');
        if (decoded is Map) {
          _verifiedPatterns
            ..clear()
            ..addAll(decoded.map((k, v) => MapEntry(k.toString(), v.toString())));
        }
      } catch (_) {}
    }
    _safeNotify();
  }

  /// Generates a task-specific, tool-tailored prompt and an optional
  /// prompt-engineering refiner brief for ChatGPT / Gemini.
  CustomizedPrompt customizePrompt({
    required String rawInstruction,
    required String taskType,
    required String targetTool,
    String? productSummary,
    bool hasRealProductPhoto = false,
    String storefrontUrl = defaultStorefront,
    String? evolutionWarning,
    String? feedbackCritique,
    List<String> priorWeaknesses = const [],
  }) {
    final cleanRaw = rawInstruction.trim();
    final tool = targetTool.trim().toLowerCase();
    final productLine = (productSummary != null && productSummary.trim().isNotEmpty)
        ? productSummary.trim()
        : 'live product catalog on $storefrontUrl (inspect real details before claiming features)';
    final photoLine = hasRealProductPhoto
        ? 'Use the attached REAL product photograph only — preserve exact colors, print, and proportions.'
        : 'No downloaded product photo staged yet — keep visual instructions anchored to real product photography (never invent fake mockups or reviews).';

    final acceptedNotes = _observations
        .where((o) => o.positive)
        .take(4)
        .map((o) => o.value)
        .toList();
    final rejectedNotes = _observations
        .where((o) => !o.positive)
        .take(4)
        .map((o) => o.value)
        .toList();

    final prefsBlock = <String>[
      if (preferredStyle.isNotEmpty) 'Visual/creative style preference: $preferredStyle.',
      if (acceptedNotes.isNotEmpty) 'Previously liked: ${acceptedNotes.join('; ')}.',
      if (rejectedNotes.isNotEmpty) 'Avoid (previously disliked): ${rejectedNotes.join('; ')}.',
      if (evolutionWarning != null && evolutionWarning.trim().isNotEmpty)
        'Reliability lesson: ${evolutionWarning.trim()}.',
    ].join(' ');

    final critiqueBlock = <String>[
      if (feedbackCritique != null && feedbackCritique.trim().isNotEmpty)
        'User improvement request: ${feedbackCritique.trim()}.',
      if (priorWeaknesses.isNotEmpty)
        'Fix these weaknesses from the previous output: ${priorWeaknesses.join('; ')}.',
    ].join(' ');

    final verifiedHint = _verifiedPatterns['$taskType:$tool'];

    final qualityCriteria = switch (taskType) {
      'image_design' => [
          'Features the real product without distorting print/logo',
          'Clean US/UK modern faith-wear aesthetic with readable mobile typography',
          'Includes clear value & storefront CTA with zero fabricated discounts/reviews',
        ],
      'video_generation' || 'video_edit' => [
          'Strong 0-2s visual hook optimized for Reels/Shorts/TikTok (9:16)',
          'Showcases the real product clearly with legible captions',
          'Zero-budget organic tone — authentic, never spammy or clickbait',
        ],
      'customer_acquisition' => [
          'Actionable zero-budget organic tactics tailored specifically to USA & UK buyers',
          'Names concrete community/content formats (no paid ads or bulk spam)',
          'Addresses actual storefront conversion gaps honestly',
        ],
      _ => [
          'Directly tied to verified $defaultBrand product data',
          'Targets USA and UK buyers with a strict ZERO budget (organic only)',
          'Concrete, ready-to-use deliverables with zero fake reviews/sales/metrics',
        ],
    };

    final toolSpecificGuidance = switch (tool) {
      'chatgpt' || 'gemini_app' =>
        'Act as a senior creative director & prompt engineer for premium Christian streetwear. Output a crisp, ready-to-paste prompt with clear subject, lighting/composition, typography/hook, target audience, and constraints. Avoid filler explanations.',
      'muse' =>
        'Return structured, concise, actionable research bullets for premium Christian streetwear: (1) USA & UK buyer motivations, (2) 3 organic short-form content concepts with hooks, (3) honest conversion/presentation fixes. Keep every idea zero-budget and authentic.',
      'canva' =>
        'Format: 1080x1350 Instagram/Pinterest poster and 1080x1920 Story variant for premium Christian streetwear. Layout: bold focal real product shot, generous negative space, high-contrast clean editorial typography, subtle brand footer "$defaultBrand". $photoLine',
      'adobe_express' =>
        'Format: clean social ad set (1:1 feed + 9:16 story) for premium Christian streetwear with refined lighting harmonization around the real product photo, crisp headline hierarchy, and minimal brand mark "$defaultBrand". $photoLine',
      'google_flow' =>
        'Aspect ratio: 9:16 vertical, 8-10 seconds. Premium Christian streetwear aesthetic: opening 2s close-up pan on the real garment/product, natural daylight urban/lifestyle mood appealing to US/UK young adults, subtle depth-of-field, steady camera motion, space left at bottom for clean captions. No distorted text, no fake logos, no artificial claims.',
      'capcut' =>
        '9:16 vertical edit (10-15s) for premium Christian streetwear: 0-2s punchy hook cut, beat-synced gentle zoom transitions (no gimmicky shakes), high-contrast mobile-safe captions, soft royalty-free ambient music, closing 2s card with honest product name, price, and link-in-bio CTA ($storefrontUrl).',
      _ => 'Produce clear, concrete, immediately usable output aligned strictly to the real goal.',
    };

    final customized = [
      'GOAL: $cleanRaw (Task: $taskType | Brand: $defaultBrand — premium Christian streetwear | Store: $storefrontUrl).',
      'PRODUCT CONTEXT (REAL): $productLine.',
      'MARKET & BUDGET: USA and UK Christian streetwear audiences. STRICT ZERO BUDGET — organic strategies only (no paid ads, paid credits, or subscriptions).',
      'TOOL EXECUTION ($tool): $toolSpecificGuidance',
      if (prefsBlock.isNotEmpty) 'LEARNED PREFERENCES: $prefsBlock',
      if (verifiedHint != null && verifiedHint.isNotEmpty)
        'VERIFIED WORKING PATTERN: $verifiedHint',
      if (critiqueBlock.isNotEmpty) 'REVISION FOCUS: $critiqueBlock',
      'QUALITY CHECKLIST: ${qualityCriteria.join(' | ')}.',
      'INTEGRITY RULE: Never invent orders, sales, traffic, testimonials, discounts, or reviews.',
    ].join('\n');

    final refinerPrompt =
        'Rewrite and upgrade the following brief into ONE crisp, high-performing prompt specifically tailored for $tool. Preserve the exact user intent, real product details, USA/UK organic zero-budget constraint, and quality checklist. Return ONLY the upgraded prompt.\n\n$customized';

    final strategySummary =
        'Tailored $taskType brief for $tool using real product context, US/UK zero-budget rules'
        '${prefsBlock.isNotEmpty ? ', and learned user preferences' : ''}'
        '${critiqueBlock.isNotEmpty ? ' (revision pass)' : ''}.';

    return CustomizedPrompt(
      originalInstruction: cleanRaw,
      taskType: taskType,
      targetTool: tool,
      customizedPrompt: customized,
      refinerPrompt: refinerPrompt,
      strategySummary: strategySummary,
      qualityCriteria: qualityCriteria,
    );
  }

  /// Evaluates real captured text output honestly against task quality criteria.
  PromptQualityEvaluation evaluateOutput({
    required String output,
    required CustomizedPrompt promptSpec,
    String productTitle = '',
  }) {
    final text = output.trim();
    if (text.isEmpty) {
      return const PromptQualityEvaluation(
        score: 0,
        weaknesses: ['No response text was captured from the app.'],
        needsImprovement: true,
        improvementDirective:
            'Re-run inside the signed-in AI app and return concise structured output.',
      );
    }

    var score = 45;
    final weaknesses = <String>[];
    final lower = text.toLowerCase();

    if (lower.contains('sign in') ||
        lower.contains('log in') ||
        lower.contains('verify you are human') ||
        lower.contains('captcha')) {
      return const PromptQualityEvaluation(
        score: 0,
        weaknesses: ['Captured screen looks like a sign-in or verification gate.'],
        needsImprovement: true,
        improvementDirective: 'User must complete sign-in manually before retry.',
      );
    }

    // Length & substance.
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    if (words >= 20) {
      score += 18;
    } else if (words >= 10) {
      score += 8;
      weaknesses.add('Output is very brief ($words words).');
    } else {
      weaknesses.add('Output is too short to be actionable ($words words).');
    }

    // Relevance to brand / actual product.
    final cleanProd = productTitle.trim().toLowerCase();
    final mentionsProduct = cleanProd.isNotEmpty &&
        cleanProd
            .split(RegExp(r'\s+'))
            .where((t) => t.length >= 3)
            .any(lower.contains);
    if (mentionsProduct || lower.contains('grace of lord')) {
      score += 15;
    } else if (cleanProd.isNotEmpty) {
      weaknesses.add('Does not clearly reference the real product ("$productTitle").');
    } else {
      score += 8;
    }

    // Structure & market fit.
    final hasStructure = text.contains('\n') ||
        text.contains('1.') ||
        text.contains('•') ||
        text.contains('- ');
    if (hasStructure) {
      score += 10;
    } else {
      weaknesses.add('Lacks clear bullet/numbered structure.');
    }

    if (lower.contains('us') ||
        lower.contains('uk') ||
        lower.contains('usa') ||
        lower.contains('organic') ||
        lower.contains('reel') ||
        lower.contains('tiktok') ||
        lower.contains('pinterest') ||
        lower.contains('shorts') ||
        lower.contains('hook')) {
      score += 12;
    } else {
      weaknesses.add('Missing concrete US/UK organic channel or hook guidance.');
    }

    // Policy & zero-budget compliance check (negation-aware so "no fake reviews" isn't penalized).
    final badEthicsPatterns = [
      RegExp(r'\bfake review(?:s)?\b', caseSensitive: false),
      RegExp(r'\bbuy followers\b', caseSensitive: false),
      RegExp(r'\bspam dm(?:s)?\b', caseSensitive: false),
      RegExp(r'\bbulk dm(?:s)?\b', caseSensitive: false),
    ];
    final hasBadEthics = badEthicsPatterns.any((pattern) {
      return pattern.allMatches(lower).any((m) {
        final before = lower.substring((m.start - 18).clamp(0, m.start), m.start);
        final negated = RegExp(r'\b(no|not|never|avoid|without|zero|don\x27t|skip)\s+$')
            .hasMatch(before);
        return !negated;
      });
    });
    if (hasBadEthics) {
      score -= 35;
      weaknesses.add('Violates organic ethics rule (fake reviews / spam / bought followers).');
    }
    if (RegExp(r'(\$\d+\s*(ad|ads|budget|spend|day))|(paid ads budget)', caseSensitive: false)
        .hasMatch(text)) {
      score -= 15;
      weaknesses.add('Suggests paid ad spend despite strict ZERO budget.');
    }

    // Check accidental prompt echo.
    final origLow = promptSpec.originalInstruction.toLowerCase();
    if (origLow.length > 8 && lower == origLow) {
      score = 10;
      weaknesses.add('Response merely echoed the prompt.');
    }

    final clamped = score.clamp(0, 100);
    final needsFix = clamped < 65 || weaknesses.length >= 2;
    final directive = needsFix
        ? 'Improve specifically by addressing: ${weaknesses.join(' ')}'
        : 'Output meets baseline quality criteria.';

    return PromptQualityEvaluation(
      score: clamped,
      weaknesses: weaknesses,
      needsImprovement: needsFix,
      improvementDirective: directive,
    );
  }

  /// Learns directly from real user feedback or corrections (never fabricates preferences).
  Future<List<String>> recordFeedback(String rawNote, {required bool positive}) async {
    final note = rawNote.trim();
    if (note.isEmpty) return const [];
    final lower = note.toLowerCase();
    final updated = <String>[];

    if (lower.contains('short') || lower.contains('concise') || lower.contains('brief')) {
      communicationVerbosity = 'concise';
      updated.add('verbosity=concise');
    } else if (lower.contains('detail') || lower.contains('longer') || lower.contains('thorough')) {
      communicationVerbosity = 'detailed';
      updated.add('verbosity=detailed');
    }
    if (lower.contains('adobe express') || lower.contains('adobe')) {
      preferredDesignTool = 'adobe_express';
      updated.add('design_tool=adobe_express');
    } else if (lower.contains('canva')) {
      preferredDesignTool = 'canva';
      updated.add('design_tool=canva');
    }
    if (lower.contains('chatgpt')) {
      preferredPromptRefiner = 'chatgpt';
      updated.add('prompt_refiner=chatgpt');
    } else if (lower.contains('gemini')) {
      preferredPromptRefiner = 'gemini_app';
      updated.add('prompt_refiner=gemini_app');
    }
    if (lower.contains('capcut')) {
      preferredVideoTool = 'capcut';
      updated.add('video_tool=capcut');
    } else if (lower.contains('flow')) {
      preferredVideoTool = 'google_flow';
      updated.add('video_tool=google_flow');
    }
    for (final style in const ['minimal', 'bold', 'cinematic', 'luxury', 'clean', 'modern', 'vintage']) {
      if (lower.contains(style)) {
        preferredStyle = style;
        updated.add('style=$style');
        break;
      }
    }

    _observations.insert(
      0,
      PreferenceObservation(
        id: _nextId('pref'),
        category: updated.isNotEmpty ? 'preference' : 'feedback',
        value: note.length > 180 ? note.substring(0, 180) : note,
        source: 'user_feedback',
        updatedAt: DateTime.now().toUtc().toIso8601String(),
        positive: positive,
      ),
    );
    if (_observations.length > 30) {
      _observations.removeRange(30, _observations.length);
    }
    await _persistPrefs();
    _safeNotify();
    return updated;
  }

  Future<void> recordVerifiedPattern({
    required String taskType,
    required String tool,
    required String summary,
  }) async {
    final key = '${taskType.trim().toLowerCase()}:${tool.trim().toLowerCase()}';
    final clean = summary.trim();
    if (clean.isEmpty) return;
    _verifiedPatterns[key] = clean.length > 260 ? clean.substring(0, 260) : clean;
    await _bridge.saveMemory(
      _keyPatterns,
      jsonEncode(_verifiedPatterns),
      memoryType: 'verified_prompt_pattern',
    );
    _safeNotify();
  }

  Future<void> updatePreference(String field, String value) async {
    final clean = value.trim();
    switch (field) {
      case 'communication_verbosity':
        if (clean == 'concise' || clean == 'balanced' || clean == 'detailed') {
          communicationVerbosity = clean;
        }
      case 'preferred_style':
        preferredStyle = clean;
      case 'preferred_design_tool':
        if (clean == 'canva' || clean == 'adobe_express') {
          preferredDesignTool = clean;
        }
      case 'preferred_prompt_refiner':
        if (clean == 'chatgpt' || clean == 'gemini_app' || clean == 'local') {
          preferredPromptRefiner = clean;
        }
      case 'preferred_video_tool':
        if (clean == 'google_flow' || clean == 'capcut') {
          preferredVideoTool = clean;
        }
      case 'report_phone_number':
        reportPhoneNumber = clean;
      case 'proactive_voice_reports':
        proactiveVoiceReports = clean == 'true' || clean == '1';
    }
    await _persistPrefs();
    _safeNotify();
  }

  Future<void> deleteObservation(String id) async {
    _observations.removeWhere((o) => o.id == id);
    await _persistPrefs();
    _safeNotify();
  }

  Future<void> deleteVerifiedPattern(String key) async {
    _verifiedPatterns.remove(key);
    await _bridge.saveMemory(
      _keyPatterns,
      jsonEncode(_verifiedPatterns),
      memoryType: 'verified_prompt_pattern',
    );
    _safeNotify();
  }

  Future<void> clearAllObservations() async {
    _observations.clear();
    preferredStyle = '';
    _verifiedPatterns.clear();
    await _persistPrefs();
    await _bridge.saveMemory(_keyPatterns, '{}', memoryType: 'verified_prompt_pattern');
    _safeNotify();
  }

  String toPromptContext() {
    final lines = <String>[
      'Communication verbosity: $communicationVerbosity.',
      'Preferred tools: design=$preferredDesignTool, prompt_refiner=$preferredPromptRefiner, video=$preferredVideoTool.',
      'Brand defaults: $defaultBrand ($defaultStorefront), USA & UK markets, ZERO budget.',
      if (preferredStyle.isNotEmpty) 'Preferred creative style: $preferredStyle.',
    ];
    for (final o in _observations.take(5)) {
      lines.add('- ${o.positive ? 'Liked' : 'Avoid'}: ${o.value}');
    }
    return lines.join('\n');
  }

  Future<void> _persistPrefs() async {
    final payload = jsonEncode({
      'communication_verbosity': communicationVerbosity,
      'preferred_style': preferredStyle,
      'preferred_design_tool': preferredDesignTool,
      'preferred_prompt_refiner': preferredPromptRefiner,
      'preferred_video_tool': preferredVideoTool,
      'report_phone_number': reportPhoneNumber,
      'proactive_voice_reports': proactiveVoiceReports,
      'observations': _observations.map((o) => o.toJson()).toList(),
    });
    await _bridge.saveMemory(
      _keyPrefs,
      payload,
      memoryType: 'user_preference',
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
