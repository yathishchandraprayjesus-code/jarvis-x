/// Pure-Dart intent understanding, normalization, follow-up context tracking,
/// and safe multi-step clause planner used by `AssistantOrchestrator`.
///
/// Guarantees that natural English, Telugu Unicode, and Tenglish commands route
/// to real executable workflows instead of falling through to a canned generic
/// capability statement.
library;

enum IntentKind {
  runAutomations,
  reminderSet,
  listReminders,
  fixJarvisX,
  museReview,
  batchVideoCampaign,
  marketingCampaign,
  socialPost,
  mediaLibrary,
  fixEverything,
  checkEverything,
  makeProfessional,
  askChatgpt,
  antigravityHandoff,
  messageContact,
  callContact,
  findContact,
  approvePending,
  rejectPending,
  continueWork,
  improveWork,
  useMuse,
  createImage,
  createVideo,
  checkOrders,
  findCustomers,
  callMeReport,
  liveBriefing,
  contentPack,
  pcStatus,
  dialogCheck,
  creativeTool,
  mediaControl,
  navigate,
  scroll,
  openApp,
  searchWeb,
  playMedia,
  rememberMemory,
  recallMemory,
  forgetMemory,
  listTasks,
  taskHistory,
  listErrors,
  cancelTask,
  projectManage,
  screenInspect,
  statusCheck,
  greeting,
  unknown,
}

enum PendingInteractionKind { messageBody, contactChoice }

class PendingInteraction {
  const PendingInteraction({
    required this.kind,
    required this.originalAction,
    this.targetName = '',
    this.targetPhone = '',
    this.channel = 'whatsapp',
    this.pendingBody = '',
    this.candidates = const [],
  });

  final PendingInteractionKind kind;
  final String originalAction; // 'message' | 'call'
  final String targetName;
  final String targetPhone;
  final String channel; // 'whatsapp' | 'sms'
  final String pendingBody;
  final List<Map<String, dynamic>> candidates;
}

class ParsedIntent {
  const ParsedIntent({
    required this.kind,
    required this.rawText,
    required this.normalizedText,
    this.slots = const {},
    this.confidence = 0.85,
  });

  final IntentKind kind;
  final String rawText;
  final String normalizedText;
  final Map<String, String> slots;
  final double confidence;

  bool get isActionable => kind != IntentKind.unknown && kind != IntentKind.greeting;
}

class IntentEngine {
  IntentEngine._();

  static final RegExp _politeLeadRe = RegExp(
    r'^(?:(?:hey|hi|ok|okay|yo|hello)\s+)?(?:jarvis(?:\s+x)?[\s,!.:-]*)?'
    r'(?:(?:please|kindly|can\s+you|could\s+you|would\s+you|will\s+you|'
    r'i\s+want\s+(?:you\s+)?to|i\s+need\s+(?:you\s+)?to|go\s+ahead\s+and|'
    r'help\s+me(?:\s+to)?|just)\s+)+',
    caseSensitive: false,
  );

  static final RegExp _politeTrailRe = RegExp(
    r'\s+(?:please|for\s+me|right\s+now|now|app|bro|thanks|thank\s+you)[.!?]*$',
    caseSensitive: false,
  );

  static final RegExp _familyAliasRe = RegExp(
    r'^(mom|mother|amma|dad|father|nanna|appa|brother|anna|sister|akka|అమ్మ|నాన్న)$',
    caseSensitive: false,
  );

  /// Strips conversational wake-word/politeness wrappers and trailing
  /// punctuation while preserving Telugu Unicode text and inner message casing.
  static String normalize(String raw) {
    var s = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    // Strip trailing sentence punctuation cleanly.
    s = s.replaceAll(RegExp(r'[.!?]+$'), '').trim();
    // Iteratively peel polite lead-ins ("Hey Jarvis, can you please ...").
    for (var i = 0; i < 3; i++) {
      final next = s.replaceFirst(_politeLeadRe, '').trim();
      if (next == s || next.isEmpty) break;
      s = next;
    }
    s = s.replaceFirst(RegExp(r'^[,;:-]+\s*'), '').trim();
    return s;
  }

  static String _stripTrailingPoliteness(String raw) {
    var s = raw.trim().replaceAll(RegExp(r'[.!?]+$'), '').trim();
    for (var i = 0; i < 2; i++) {
      final next = s.replaceFirst(_politeTrailRe, '').trim();
      if (next == s || next.isEmpty) break;
      s = next;
    }
    return s;
  }

  /// Splits explicit multi-step commands ("Open Canva and check orders",
  /// "Create a video then open CapCut") ONLY when every segment parses to an
  /// actionable intent. Single messages containing "and" stay intact.
  static List<ParsedIntent> plan(
    String raw, {
    PendingInteraction? pending,
    bool hasPausedOrIncomplete = false,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];

    // Follow-up answers to a pending clarification should stay single-turn.
    if (pending != null) {
      final resolved = _tryResolvePending(trimmed, pending);
      if (resolved != null) return [resolved];
    }

    final single = parse(trimmed, hasPausedOrIncomplete: hasPausedOrIncomplete);
    // Do not split explicit free-form message/memory/search/prompt payloads.
    if (single.kind == IntentKind.messageContact ||
        single.kind == IntentKind.rememberMemory ||
        single.kind == IntentKind.searchWeb ||
        single.kind == IntentKind.batchVideoCampaign ||
        single.kind == IntentKind.fixJarvisX ||
        single.kind == IntentKind.museReview ||
        single.kind == IntentKind.socialPost ||
        single.kind == IntentKind.reminderSet) {
      return [single];
    }

    final parts = trimmed
        .split(RegExp(r'\s+(?:and\s+then|then|and)\s+|;\s*', caseSensitive: false))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();

    if (parts.length >= 2 && parts.length <= 4) {
      final leadOpen = RegExp(r'^(?:hey\s+jarvis[, ]+)?(?:please\s+)?(?:open|launch|start)\s+', caseSensitive: false).hasMatch(parts.first);
      final parsedParts = <ParsedIntent>[];
      for (var i = 0; i < parts.length; i++) {
        var p = parse(parts[i], hasPausedOrIncomplete: hasPausedOrIncomplete);
        // Distribute "open" verb safely for "Open Instagram and WhatsApp" only if clause matches a known app/tool.
        if (i > 0 && !p.isActionable && leadOpen && _isKnownBareApp(parts[i])) {
          p = parse('open ${parts[i]}', hasPausedOrIncomplete: hasPausedOrIncomplete);
        }
        parsedParts.add(p);
      }
      if (parsedParts.every((p) => p.isActionable)) {
        return parsedParts;
      }
    }
    return [single];
  }

  static bool _isKnownBareApp(String raw) {
    final clean = raw.toLowerCase().replaceAll(RegExp(r'[.!?]+$'), '').trim();
    const knownApps = {
      'whatsapp', 'instagram', 'insta', 'ig', 'canva', 'capcut', 'adobe express',
      'google flow', 'muse', 'youtube', 'chrome', 'browser', 'facebook', 'fb',
      'tiktok', 'pinterest', 'twitter', 'x', 'linkedin', 'telegram', 'gmail',
      'maps', 'camera', 'gallery', 'settings', 'dialer', 'phone', 'contacts',
      'messages', 'samsung messages', 'spotify', 'chatgpt', 'gemini', 'claude',
    };
    return knownApps.contains(clean);
  }

  static ParsedIntent? _tryResolvePending(String raw, PendingInteraction pending) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[.!?]+$'), '').trim();
    final lower = cleaned.toLowerCase();
    if (lower == 'cancel' || lower == 'nevermind' || lower == 'never mind' || lower == 'stop' || lower == 'forget it') {
      return ParsedIntent(
        kind: IntentKind.rejectPending,
        rawText: raw,
        normalizedText: cleaned,
        slots: const {'clear_pending': '1'},
      );
    }

    if (pending.kind == PendingInteractionKind.messageBody && cleaned.isNotEmpty) {
      // Allow user to switch command explicitly ("open instagram" instead of replying).
      final direct = parse(cleaned);
      if (direct.kind == IntentKind.openApp ||
          direct.kind == IntentKind.callContact ||
          direct.kind == IntentKind.checkOrders ||
          direct.kind == IntentKind.navigate) {
        return null;
      }
      final body = cleaned.replaceFirst(RegExp(r'^(?:say|tell\s+(?:him|her|them)|send)\s+', caseSensitive: false), '').trim();
      return ParsedIntent(
        kind: IntentKind.messageContact,
        rawText: raw,
        normalizedText: body.isEmpty ? cleaned : body,
        slots: {
          'contact_name': pending.targetName,
          if (pending.targetPhone.isNotEmpty) 'phone_number': pending.targetPhone,
          'message': body.isEmpty ? cleaned : body,
          'channel': pending.channel,
        },
        confidence: 0.94,
      );
    }

    if (pending.kind == PendingInteractionKind.contactChoice && pending.candidates.isNotEmpty) {
      Map<String, dynamic>? picked;
      final numMatch = RegExp(r'^(?:option\s+|number\s+|#)?([1-5])$', caseSensitive: false).firstMatch(lower);
      if (numMatch != null) {
        final idx = int.parse(numMatch.group(1)!) - 1;
        if (idx >= 0 && idx < pending.candidates.length) picked = pending.candidates[idx];
      } else if (lower == 'first' || lower == '1st') {
        picked = pending.candidates.first;
      } else if ((lower == 'second' || lower == '2nd') && pending.candidates.length >= 2) {
        picked = pending.candidates[1];
      } else if ((lower == 'third' || lower == '3rd') && pending.candidates.length >= 3) {
        picked = pending.candidates[2];
      } else {
        for (final c in pending.candidates) {
          final cn = (c['name']?.toString() ?? '').toLowerCase();
          if (cn.isNotEmpty && (cn == lower || cn.contains(lower) || lower.contains(cn))) {
            picked = c;
            break;
          }
        }
      }
      if (picked != null) {
        final name = picked['name']?.toString() ?? '';
        final phone = picked['phone']?.toString() ?? '';
        if (pending.originalAction == 'call') {
          return ParsedIntent(
            kind: IntentKind.callContact,
            rawText: raw,
            normalizedText: name,
            slots: {'contact_name': name, 'phone_number': phone},
            confidence: 0.95,
          );
        }
        return ParsedIntent(
          kind: IntentKind.messageContact,
          rawText: raw,
          normalizedText: name,
          slots: {
            'contact_name': name,
            'phone_number': phone,
            'message': pending.pendingBody,
            'channel': pending.channel,
          },
          confidence: 0.95,
        );
      }
    }
    return null;
  }

  static ParsedIntent parse(
    String raw, {
    bool hasPausedOrIncomplete = false,
  }) {
    final norm = normalize(raw);
    final lower = norm.toLowerCase();
    final trimmedLower = _stripTrailingPoliteness(norm).toLowerCase();

    ParsedIntent hit(IntentKind kind, [Map<String, String> slots = const {}, double conf = 0.9]) =>
        ParsedIntent(kind: kind, rawText: raw, normalizedText: norm, slots: slots, confidence: conf);

    // 1. Automations
    if (trimmedLower == 'run automations' ||
        trimmedLower == 'run my automations' ||
        trimmedLower == 'run scheduled tasks' ||
        trimmedLower == 'execute automations') {
      return hit(IntentKind.runAutomations);
    }

    // 2. Reminders
    if (trimmedLower == 'list reminders' ||
        trimmedLower == 'show reminders' ||
        trimmedLower == 'my reminders' ||
        trimmedLower == 'reminders') {
      return hit(IntentKind.listReminders);
    }
    if (lower.startsWith('remind me') ||
        lower.startsWith('set a reminder') ||
        lower.startsWith('set reminder') ||
        (lower.contains('in ') && lower.contains('remind'))) {
      return hit(IntentKind.reminderSet, {'text': norm});
    }

    // 3. Dedicated dev / Muse review / batch multi-video / social post
    if (lower.contains('fix the jarvis x project') ||
        lower.contains('fix jarvis x') ||
        lower.contains('debug jarvis x') ||
        lower.contains('repair jarvis x') ||
        lower.contains('repair your project') ||
        lower.contains('repair yourself')) {
      return hit(IntentKind.fixJarvisX);
    }
    if (trimmedLower == 'prepare muse review' ||
        trimmedLower == 'share review with muse' ||
        trimmedLower == 'muse review' ||
        trimmedLower == 'ask muse to review') {
      return hit(IntentKind.museReview);
    }

    final batchVideoMatch = RegExp(
      r'\b(?:create|make|generate|plan)\s+(one|two|three|four|five|[1-5])\s+(?:[a-z]+\s+){0,3}videos?\b',
      caseSensitive: false,
    ).firstMatch(norm);
    final multiVideoEditMatch = lower.contains('videos') &&
        (lower.contains('capcut') || lower.contains('caption') || lower.contains('publish') || lower.contains('edit them'));
    if (batchVideoMatch != null || multiVideoEditMatch) {
      return hit(IntentKind.batchVideoCampaign, {
        'objective': raw.trim(),
        'video_count': parseVideoCount(batchVideoMatch?.group(1) ?? lower).toString(),
        'platform': detectSocialPlatform(lower),
      });
    }

    final socialPostMatch = RegExp(
      r'^(?:post|publish|share)\s+(?:to|on)\s+(instagram|youtube|facebook|tiktok|pinterest|x|twitter|linkedin)(?:\s+(.+))?$',
      caseSensitive: false,
    ).firstMatch(norm);
    if (socialPostMatch != null) {
      final rawPlat = socialPostMatch.group(1)!.toLowerCase();
      return hit(IntentKind.socialPost, {
        'platform': rawPlat == 'twitter' ? 'x' : rawPlat,
        'caption': (socialPostMatch.group(2) ?? '').trim(),
      });
    }

    // 4. Memory, tasks, history, errors, projects
    final rememberMatch = RegExp(
      r'^(?:remember(?:\s+that)?|save\s+(?:in\s+)?memory|note\s+that)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(norm);
    if (rememberMatch != null) {
      final payload = rememberMatch.group(1)!.trim();
      final eq = RegExp(r'^([a-zA-Z0-9_ -]{2,32})\s*(?:is|=|:)\s*(.+)$').firstMatch(payload);
      return hit(IntentKind.rememberMemory, {
        'key': (eq != null ? eq.group(1)! : 'note_${payload.split(' ').take(2).join('_')}').trim(),
        'content': (eq != null ? eq.group(2)! : payload).trim(),
      });
    }
    if (trimmedLower.contains('what do you remember') ||
        trimmedLower == 'show memories' ||
        trimmedLower == 'my memories' ||
        trimmedLower == 'list memories' ||
        trimmedLower == 'show memory') {
      return hit(IntentKind.recallMemory);
    }
    final forgetMatch = RegExp(r'^(?:forget|delete\s+memory|remove\s+memory)\s+(.+)$', caseSensitive: false).firstMatch(norm);
    if (forgetMatch != null) {
      return hit(IntentKind.forgetMemory, {'query': forgetMatch.group(1)!.trim()});
    }

    if (trimmedLower == 'my media' ||
        trimmedLower == 'media library' ||
        trimmedLower == 'list media' ||
        trimmedLower == 'show my photos' ||
        trimmedLower == 'show media') {
      return hit(IntentKind.mediaLibrary);
    }

    if (trimmedLower == 'task history' ||
        trimmedLower == 'show history' ||
        trimmedLower == 'completed tasks' ||
        trimmedLower == 'show completed tasks') {
      return hit(IntentKind.taskHistory);
    }
    if (trimmedLower == 'show errors' ||
        trimmedLower == 'list errors' ||
        trimmedLower == 'error report' ||
        trimmedLower == 'failed tasks' ||
        trimmedLower == 'what failed' ||
        trimmedLower == 'any errors') {
      return hit(IntentKind.listErrors);
    }
    final cancelTaskMatch = RegExp(r'^cancel\s+task\s+(.+)$', caseSensitive: false).firstMatch(norm);
    if (cancelTaskMatch != null) {
      return hit(IntentKind.cancelTask, {'query': cancelTaskMatch.group(1)!.trim()});
    }
    if (trimmedLower == 'tasks' ||
        trimmedLower == 'show tasks' ||
        trimmedLower == 'my tasks' ||
        trimmedLower == 'list tasks' ||
        trimmedLower == 'active tasks' ||
        norm.contains('టాస్కులు')) {
      return hit(IntentKind.listTasks);
    }

    final createProjMatch = RegExp(r'^(?:create|add|new)\s+project\s+(.+)$', caseSensitive: false).firstMatch(norm);
    if (createProjMatch != null) {
      return hit(IntentKind.projectManage, {'action': 'create', 'name': createProjMatch.group(1)!.trim()});
    }
    final switchProjMatch = RegExp(r'^(?:switch|open|use)\s+project\s+(.+)$', caseSensitive: false).firstMatch(norm);
    if (switchProjMatch != null) {
      return hit(IntentKind.projectManage, {'action': 'switch', 'name': switchProjMatch.group(1)!.trim()});
    }
    if (trimmedLower == 'list projects' || trimmedLower == 'show projects' || trimmedLower == 'my projects' || trimmedLower == 'projects') {
      return hit(IntentKind.projectManage, {'action': 'list'});
    }

    // 5. Autonomous repair, collaboration, diagnostics
    if (trimmedLower == 'fix everything' || trimmedLower.startsWith('fix all')) {
      return hit(IntentKind.fixEverything);
    }
    if (trimmedLower == 'fix it' || trimmedLower == 'fix this' || trimmedLower == 'try again' || trimmedLower == 'retry') {
      return hit(IntentKind.continueWork, {'retry_hint': '1'});
    }
    if (trimmedLower == 'check everything' || trimmedLower == 'full check') {
      return hit(IntentKind.checkEverything);
    }
    if (trimmedLower == 'make it professional' || trimmedLower.startsWith('make it more professional')) {
      return hit(IntentKind.makeProfessional);
    }
    if (trimmedLower == 'ask chatgpt' || lower.startsWith('ask chatgpt ')) {
      return hit(IntentKind.askChatgpt, {
        'prompt': norm.replaceFirst(RegExp(r'^ask\s+chatgpt[: ]*', caseSensitive: false), '').trim(),
      });
    }
    if (trimmedLower == 'give it to antigravity' || trimmedLower == 'send to antigravity') {
      return hit(IntentKind.antigravityHandoff);
    }

    // 6. Approvals & continuation
    if (trimmedLower == 'yes' ||
        trimmedLower == 'do it' ||
        trimmedLower == 'go ahead' ||
        trimmedLower == 'ok do it' ||
        trimmedLower == 'approve' ||
        trimmedLower == 'confirmed') {
      return hit(IntentKind.approvePending);
    }
    if (trimmedLower == 'no' || trimmedLower == 'cancel that' || trimmedLower == 'reject') {
      return hit(IntentKind.rejectPending);
    }
    if (trimmedLower == 'continue' ||
        trimmedLower == 'continue workflow' ||
        (trimmedLower == 'resume' && hasPausedOrIncomplete) ||
        norm.contains('కొనసాగించు')) {
      return hit(IntentKind.continueWork);
    }
    if (lower.startsWith('make it better') ||
        lower.startsWith('make this better') ||
        lower.startsWith('improve it') ||
        lower.startsWith('improve this') ||
        lower.startsWith('improve campaign')) {
      final critique = norm
          .replaceFirst(
            RegExp(r'^(?:make it better|make this better|improve it|improve this|improve campaign)[,: ]*', caseSensitive: false),
            '',
          )
          .trim();
      return hit(IntentKind.improveWork, {'feedback': critique});
    }

    // 7. Telugu / Tenglish natural messaging & calls
    final teluguMomMsg = RegExp(r'^అమ్మకు(?:\s+చెప్పు|\s+మెసేజ్(?:\s+చేయి)?)?\s*(.*)$').firstMatch(norm);
    if (teluguMomMsg != null) {
      return hit(IntentKind.messageContact, {
        'contact_name': 'అమ్మ',
        'message': teluguMomMsg.group(1)!.trim(),
        'channel': 'whatsapp',
      });
    }
    final tenglishMsg = RegExp(
      r'^([a-zA-Z\u0C00-\u0C7F]+)\s+ki\s+(?:whatsapp|msg|message|sms)\s+(?:cheyi|pettu|pampu)(?:\s+(.+))?$',
      caseSensitive: false,
    ).firstMatch(norm);
    if (tenglishMsg != null) {
      final ch = lower.contains('sms') ? 'sms' : 'whatsapp';
      return hit(IntentKind.messageContact, {
        'contact_name': tenglishMsg.group(1)!.trim(),
        'message': (tenglishMsg.group(2) ?? '').trim(),
        'channel': ch,
      });
    }
    final tenglishCall = RegExp(
      r'^([a-zA-Z\u0C00-\u0C7F]+)\s+ki\s+(?:call|phone)\s+cheyi$',
      caseSensitive: false,
    ).firstMatch(norm);
    if (tenglishCall != null) {
      return hit(IntentKind.callContact, {'contact_name': tenglishCall.group(1)!.trim()});
    }
    final tenglishOpen = RegExp(
      r'^([a-zA-Z0-9 ]+?)\s+(?:open\s+cheyi|teruvu)$',
      caseSensitive: false,
    ).firstMatch(norm);
    if (tenglishOpen != null) {
      return hit(IntentKind.openApp, {'app_name': tenglishOpen.group(1)!.trim()});
    }

    // 8. English messaging (any contact, WhatsApp or SMS, with or without message body)
    final sendMsgToMatch = RegExp(
      r'^send\s+(?:a\s+)?(?:(whatsapp|sms|text)\s+)?(?:message|msg|text)?\s*(?:to\s+)([a-zA-Z\u0C00-\u0C7F][a-zA-Z0-9\u0C00-\u0C7F ]{0,28}?)(?:\s+(?:saying|that|:)\s+(.+))?$',
      caseSensitive: false,
    ).firstMatch(norm);
    if (sendMsgToMatch != null) {
      final chanHint = (sendMsgToMatch.group(1) ?? '').toLowerCase();
      final channel = chanHint == 'sms' ? 'sms' : 'whatsapp';
      final rawTarget = sendMsgToMatch.group(2)!.trim();
      final explicitBody = (sendMsgToMatch.group(3) ?? '').trim();
      if (explicitBody.isNotEmpty || !rawTarget.contains(' ')) {
        return hit(IntentKind.messageContact, {
          'contact_name': rawTarget,
          'message': explicitBody,
          'channel': channel,
        });
      }
      final split = RegExp(r'^([a-zA-Z\u0C00-\u0C7F]+)\s+(.+)$').firstMatch(rawTarget);
      return hit(IntentKind.messageContact, {
        'contact_name': split?.group(1)?.trim() ?? rawTarget,
        'message': split?.group(2)?.trim() ?? '',
        'channel': channel,
      });
    }
    final sendNameMsgMatch = RegExp(
      r'^send\s+([a-zA-Z\u0C00-\u0C7F]+)\s+(?:a\s+)?(?:(whatsapp|sms|text)\s+)?(?:message|msg|text)(?:\s+(?:saying|that|:)\s*|\s+)(.+)$',
      caseSensitive: false,
    ).firstMatch(norm);
    if (sendNameMsgMatch != null) {
      final chanHint = (sendNameMsgMatch.group(2) ?? '').toLowerCase();
      return hit(IntentKind.messageContact, {
        'contact_name': sendNameMsgMatch.group(1)!.trim(),
        'message': sendNameMsgMatch.group(3)!.trim(),
        'channel': chanHint == 'sms' ? 'sms' : 'whatsapp',
      });
    }
    final quickMsgMatch = RegExp(
      r'^(tell|message|msg|text|whatsapp|sms)\s+([a-zA-Z\u0C00-\u0C7F]+)(?:\s+(?:that|saying|:)?\s*(.+))?$',
      caseSensitive: false,
    ).firstMatch(norm);
    if (quickMsgMatch != null) {
      final verb = quickMsgMatch.group(1)!.toLowerCase();
      final target = quickMsgMatch.group(2)!.trim();
      final body = (quickMsgMatch.group(3) ?? '').trim();
      const nonContactTargets = {
        'open', 'app', 'me', 'message', 'messages', 'chat', 'chats',
        'business', 'web', 'settings', 'status', 'inbox', 'dm', 'dms',
      };
      if (!nonContactTargets.contains(target.toLowerCase())) {
        // Family alias or explicit body -> message; bare single name like "message Rahul" -> clarify body after lookup.
        if (_familyAliasRe.hasMatch(target) || body.isNotEmpty || verb != 'tell') {
          final isSms = verb == 'sms' || body.toLowerCase().startsWith('via sms');
          return hit(IntentKind.messageContact, {
            'contact_name': target,
            'message': body.replaceFirst(RegExp(r'^via\s+(?:sms|whatsapp)\s*', caseSensitive: false), '').trim(),
            'channel': isSms ? 'sms' : 'whatsapp',
          });
        }
      } else if ((verb == 'whatsapp' || verb == 'sms') &&
          const {'message', 'messages', 'chat', 'chats', 'business', 'web', 'inbox'}.contains(target.toLowerCase())) {
        return hit(IntentKind.openApp, {'app_name': '$verb $target'});
      }
    }

    // 9. Contact search & calling
    final findContactMatch = RegExp(
      r'^(?:find\s+contact|search\s+contact|lookup\s+contact|who\s+is|phone\s+number\s+(?:for|of)|number\s+(?:for|of))\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(norm);
    if (findContactMatch != null) {
      return hit(IntentKind.findContact, {'name': _stripTrailingPoliteness(findContactMatch.group(1)!)});
    }
    if (trimmedLower == 'call me' || trimmedLower == 'call me with report') {
      return hit(IntentKind.callMeReport);
    }
    final callMatch = RegExp(r'^(?:call|dial|ring|phone)\s+(.+)$', caseSensitive: false).firstMatch(norm);
    if (callMatch != null) {
      final target = _stripTrailingPoliteness(callMatch.group(1)!);
      if (target.isNotEmpty && target.toLowerCase() != 'app') {
        return hit(IntentKind.callContact, {'contact_name': target});
      }
    }

    // 10. Campaign, orders, customers, creative intents
    if (lower.startsWith('start a campaign') ||
        lower.startsWith('start campaign') ||
        lower.startsWith('launch a campaign') ||
        lower.startsWith('launch campaign') ||
        lower.startsWith('run a campaign') ||
        lower.startsWith('run campaign') ||
        lower.contains('campaign about our') ||
        lower.contains('campaign for our') ||
        lower.contains('campaign for ') ||
        lower.contains('promote our ') ||
        lower.contains('market our ') ||
        lower.contains('do everything') ||
        lower.contains('handle the campaign') ||
        lower.contains('handle campaign') ||
        lower.contains('run the campaign') ||
        lower.contains('campaign start cheyi') ||
        (lower.contains('grace of lord') && (lower.contains('marketing') || lower.contains('campaign') || lower.contains('customer')))) {
      return hit(IntentKind.marketingCampaign, {
        'objective': lower.contains('do everything')
            ? 'Full zero-budget GRACE OF LORD USA/UK campaign (audit, prompt refinement, Muse research, designs, video brief, and conversion check)'
            : raw.trim(),
        'include_video': (lower.contains('video') || lower.contains('flow') || lower.contains('campaign') || lower.contains('reel')).toString(),
      });
    }

    if (lower.contains('check orders') ||
        trimmedLower == 'orders' ||
        lower.contains('orders chudu') ||
        lower.contains('check sales') ||
        lower.contains('check visitors') ||
        lower.contains('any orders')) {
      return hit(IntentKind.checkOrders);
    }
    if (lower.contains('find customers') ||
        lower.contains('get customers') ||
        lower.contains('more customers')) {
      return hit(IntentKind.findCustomers);
    }

    if (trimmedLower == 'use muse' || trimmedLower == 'ask muse') {
      return hit(IntentKind.useMuse);
    }

    if (RegExp(r'\b(?:create|make|generate|design)\s+(?:a\s+|an\s+|some\s+)?(?:poster|posters|picture|pictures|image|images|flyer|banner|thumbnail|ad\s+image)\b', caseSensitive: false)
            .hasMatch(lower) ||
        lower.contains('poster cheyi')) {
      if (lower.contains('adobe express')) return hit(IntentKind.creativeTool, {'tool': 'adobe_express', 'brief': raw.trim()});
      if (lower.contains('canva') || norm.contains('కాన్వా')) return hit(IntentKind.creativeTool, {'tool': 'canva', 'brief': raw.trim()});
      if (lower.contains('muse') || norm.contains('మ్యూజ్')) return hit(IntentKind.creativeTool, {'tool': 'muse', 'brief': raw.trim()});
      return hit(IntentKind.createImage, {'instruction': raw.trim()});
    }

    if (RegExp(r'\b(?:create|make|generate|shoot|produce)\s+(?:a\s+|an\s+|some\s+)?(?:promo\s+|product\s+|short\s+|reel\s+)?videos?\b', caseSensitive: false)
            .hasMatch(lower) ||
        lower.contains('video tayaru cheyi') ||
        lower.contains('video cheyi')) {
      if (lower.contains('capcut') || norm.contains('క్యాప్')) return hit(IntentKind.creativeTool, {'tool': 'capcut', 'brief': raw.trim()});
      if (lower.contains('canva') || norm.contains('కాన్వా')) return hit(IntentKind.creativeTool, {'tool': 'canva', 'brief': raw.trim()});
      if (lower.contains('adobe express')) return hit(IntentKind.creativeTool, {'tool': 'adobe_express', 'brief': raw.trim()});
      if (lower.contains('muse') || norm.contains('మ్యూజ్')) return hit(IntentKind.creativeTool, {'tool': 'muse', 'brief': raw.trim()});
      return hit(IntentKind.createVideo, {'instruction': raw.trim()});
    }

    if (lower.contains('content pack') || lower.contains('social content') || lower.contains('captions')) {
      return hit(IntentKind.contentPack, {'objective': raw.trim()});
    }

    // 11. Screen, PC, briefings, status
    if (lower.contains('what\'s happening') ||
        lower.contains('whats happening') ||
        lower.contains('what is happening') ||
        norm.contains('ఏం జరుగుతోంది')) {
      return hit(IntentKind.liveBriefing);
    }
    if (lower.contains('pc status') || lower.contains('windows status') || lower.contains('check pc')) {
      return hit(IntentKind.pcStatus);
    }
    if (lower.contains('dialog') || lower.contains('screen error')) {
      return hit(IntentKind.dialogCheck);
    }
    if (lower.contains('what is on my screen') ||
        lower.contains('whats on my screen') ||
        lower.contains('what\'s on my screen') ||
        lower.contains('inspect screen') ||
        lower.contains('read my screen') ||
        lower.contains('read the screen')) {
      return hit(IntentKind.screenInspect);
    }

    // 12. Open explicit apps FIRST when verb is "open"/"launch"/"start" (so "open Instagram" always runs open_app).
    final openMatch = RegExp(r'^(?:open|launch|start)\s+(.+)$', caseSensitive: false).firstMatch(norm);
    if (openMatch != null) {
      final target = _stripTrailingPoliteness(openMatch.group(1)!);
      final tl = target.toLowerCase();
      if (tl.startsWith('canva')) return hit(IntentKind.creativeTool, {'tool': 'canva', 'brief': raw.trim()});
      if (tl.startsWith('adobe express')) return hit(IntentKind.creativeTool, {'tool': 'adobe_express', 'brief': raw.trim()});
      if (tl.startsWith('google flow') || tl == 'flow') return hit(IntentKind.creativeTool, {'tool': 'google_flow', 'brief': raw.trim()});
      if (tl.startsWith('capcut')) return hit(IntentKind.creativeTool, {'tool': 'capcut', 'brief': raw.trim()});
      if (tl.startsWith('muse')) return hit(IntentKind.creativeTool, {'tool': 'muse', 'brief': raw.trim()});
      if (tl.isNotEmpty) return hit(IntentKind.openApp, {'app_name': target});
    }

    // Creative tool mentions without "open"
    if (lower.contains('adobe express')) return hit(IntentKind.creativeTool, {'tool': 'adobe_express', 'brief': raw.trim()});
    if (lower.contains('canva') || norm.contains('కాన్వా')) return hit(IntentKind.creativeTool, {'tool': 'canva', 'brief': raw.trim()});
    if (lower.contains('google flow') || lower.contains('labs.google') || norm.contains('గూగుల్ ఫ్లో')) {
      return hit(IntentKind.creativeTool, {'tool': 'google_flow', 'brief': raw.trim()});
    }
    if (lower.contains('capcut') || norm.contains('క్యాప్')) return hit(IntentKind.creativeTool, {'tool': 'capcut', 'brief': raw.trim()});
    if (lower.contains('muse') || norm.contains('మ్యూజ్')) return hit(IntentKind.creativeTool, {'tool': 'muse', 'brief': raw.trim()});

    // 13. Media, dialer shortcut, navigation, scroll
    if (trimmedLower == 'pause' || trimmedLower == 'pause music' || norm.contains('పాజ్')) {
      return hit(IntentKind.mediaControl, {'action': 'pause'});
    }
    if (trimmedLower == 'resume' || trimmedLower == 'resume music') {
      return hit(IntentKind.mediaControl, {'action': 'resume'});
    }
    if (trimmedLower == 'next' || trimmedLower == 'skip' || trimmedLower == 'next song') {
      return hit(IntentKind.mediaControl, {'action': 'next'});
    }
    if (lower.contains('volume up') || lower.contains('louder')) {
      return hit(IntentKind.mediaControl, {'action': 'volume_up'});
    }
    if (lower.contains('volume down') || lower.contains('quieter')) {
      return hit(IntentKind.mediaControl, {'action': 'volume_down'});
    }
    if (trimmedLower == 'dialer' ||
        trimmedLower == 'phone' ||
        trimmedLower == 'phone app' ||
        norm.contains('డయలర్') ||
        (norm.contains('ఫోన్') && norm.contains('ఓపెన్'))) {
      return hit(IntentKind.openApp, {'app_name': 'dialer'});
    }
    if (trimmedLower == 'back' || trimmedLower == 'go back' || norm.contains('వెనక్కి') || lower.contains('venakki')) {
      return hit(IntentKind.navigate, {'action': 'back'});
    }
    if (trimmedLower == 'home' || trimmedLower == 'go home' || norm.contains('హోమ్')) {
      return hit(IntentKind.navigate, {'action': 'home'});
    }
    if (lower.contains('scroll down') || norm.contains('కిందకు') || lower.contains('kindaku')) {
      return hit(IntentKind.scroll, {'direction': 'forward'});
    }
    if (lower.contains('scroll up') || norm.contains('పైకి') || lower.contains('paiki')) {
      return hit(IntentKind.scroll, {'direction': 'backward'});
    }

    // 14. Search & play
    final searchMatch = RegExp(r'^(?:search(?:\s+for)?|google|look\s+up)\s+(.+)$', caseSensitive: false).firstMatch(norm);
    if (searchMatch != null) {
      return hit(IntentKind.searchWeb, {'query': _stripTrailingPoliteness(searchMatch.group(1)!)});
    }
    final playMatch = RegExp(r'^play\s+(.+)$', caseSensitive: false).firstMatch(norm);
    if (playMatch != null) {
      return hit(IntentKind.playMedia, {'query': _stripTrailingPoliteness(playMatch.group(1)!)});
    }

    if (lower.contains('status') || lower.contains('permission') || norm.contains('స్థితి')) {
      return hit(IntentKind.statusCheck);
    }

    if (RegExp(r'^(hi|hello|hey|good\s+(?:morning|afternoon|evening)|namaste|నమస్కారం|thanks|thank\s+you|ధన్యవాదాలు|bye)$', caseSensitive: false)
        .hasMatch(trimmedLower)) {
      return hit(IntentKind.greeting);
    }

    return hit(IntentKind.unknown, const {}, 0.0);
  }

  static int parseVideoCount(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('five') || RegExp(r'\b5\b').hasMatch(lower)) return 5;
    if (lower.contains('four') || RegExp(r'\b4\b').hasMatch(lower)) return 4;
    if (lower.contains('three') || RegExp(r'\b3\b').hasMatch(lower)) return 3;
    if (lower.contains('two') || RegExp(r'\b2\b').hasMatch(lower)) return 2;
    if (lower.contains('one') || RegExp(r'\b1\b').hasMatch(lower)) return 1;
    return 3;
  }

  static String detectSocialPlatform(String lower) {
    if (lower.contains('youtube') || lower.contains('shorts')) return 'youtube';
    if (lower.contains('tiktok')) return 'tiktok';
    if (lower.contains('facebook')) return 'facebook';
    if (lower.contains('pinterest')) return 'pinterest';
    if (lower.contains('linkedin')) return 'linkedin';
    if (lower.contains('twitter') || RegExp(r'\bx\b').hasMatch(lower)) return 'x';
    return 'instagram';
  }
}
