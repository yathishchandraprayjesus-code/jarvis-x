import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'authorization_policy.dart';
import 'models.dart';
import 'native_bridge.dart';
import 'resource_scheduler.dart';
import 'tool_registry.dart';

/// Central Assistant Orchestrator.
///
/// NOTE: Uses the existing working Gemini API integration (AiHttpBridge.kt is
/// untouched). Focuses strictly on real device execution, eliminating repeated
/// confirmation loops, fixing stuck task indicators, and English/Telugu NLU.
class AssistantOrchestrator extends ChangeNotifier {
  AssistantOrchestrator({required this.bridge}) {
    scheduler = ResourceScheduler(bridge);
    policy = AuthorizationPolicy(bridge);
    tools = JarvisToolRegistry(bridge: bridge, scheduler: scheduler, policy: policy);
    scheduler.addListener(notifyListeners);
  }

  final JarvisBridge bridge;
  late final ResourceScheduler scheduler;
  late final AuthorizationPolicy policy;
  late final JarvisToolRegistry tools;

  StreamSubscription<Map<String, dynamic>>? _eventSub;
  String _conversationId = 'conv_main';
  final List<ChatMessage> _messages = [];
  final Set<String> _resolvedApprovalIds = {};
  List<PermissionItem> _permissions = [];
  VoiceStatus _voice = const VoiceStatus();
  ScreenVisionStatus _vision = const ScreenVisionStatus();
  AiConfigStatus _aiConfig = const AiConfigStatus();
  bool _busy = false;
  bool _speakReplies = true;

  List<ChatMessage> get messages => List.unmodifiable(_messages);
  List<PermissionItem> get permissions => List.unmodifiable(_permissions);
  VoiceStatus get voice => _voice;
  ScreenVisionStatus get vision => _vision;
  AiConfigStatus get aiConfig => _aiConfig;
  bool get isBusy => _busy;
  bool get speakReplies => _speakReplies;

  int get grantedPermissionCount =>
      _permissions.where((p) => p.effectiveBucket == 'granted').length;
  int get restrictedPermissionCount =>
      _permissions.where((p) => p.effectiveBucket == 'restricted').length;
  int get missingPermissionCount =>
      _permissions.where((p) => p.effectiveBucket == 'missing').length;

  Future<void> initialize() async {
    _eventSub?.cancel();
    _eventSub = bridge.events.listen(_handleNativeEvent);

    _conversationId = await bridge.ensureConversation();
    final loadedMsgs = await bridge.listMessages(_conversationId, limit: 60);
    _messages
      ..clear()
      ..addAll(loadedMsgs);
    if (_messages.isEmpty) {
      _messages.add(
        ChatMessage(
          id: 'welcome',
          role: 'assistant',
          content:
              'Hi, I\'m JARVIS X. Speak or type in English or Telugu — I\'ll execute, verify, and report back clearly.',
          createdAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
    }

    final results = await Future.wait([
      bridge.getPermissionsSnapshot(),
      bridge.getVoiceStatus(),
      bridge.getScreenVisionStatus(),
      bridge.getAiConfig(),
      bridge.getSetting('speak_replies'),
      policy.load(),
      scheduler.loadPersisted(),
    ]);
    _permissions = results[0] as List<PermissionItem>;
    _voice = results[1] as VoiceStatus;
    _vision = results[2] as ScreenVisionStatus;
    _aiConfig = results[3] as AiConfigStatus;
    _speakReplies = (results[4] as String?) != '0';
    notifyListeners();
  }

  void _handleNativeEvent(Map<String, dynamic> event) {
    final type = event['type']?.toString();
    switch (type) {
      case 'voice_state':
        _voice = VoiceStatus.fromMap(event, previous: _voice);
        notifyListeners();
      case 'voice_level':
        final level = (event['level'] as num?)?.toDouble() ?? 0.0;
        _voice = _voice.copyWith(audioLevel: level);
        notifyListeners();
      case 'voice_partial':
        _voice = _voice.copyWith(partialText: event['text']?.toString() ?? '');
        notifyListeners();
      case 'tts_ready':
        _voice = _voice.copyWith(
          ttsReady: true,
          ttsTeluguStatus: event['telugu_status']?.toString(),
        );
        notifyListeners();
      case 'speech_notice':
        _appendLocalAssistant(
          event['message']?.toString() ?? 'Speech notice.',
          badge: 'Voice pack',
        );
      case 'screen_vision_state':
        _vision = ScreenVisionStatus.fromMap(event);
        notifyListeners();
      case 'permissions_changed':
        final raw = event['permissions'];
        if (raw is List) {
          _permissions = raw
              .whereType<Map<Object?, Object?>>()
              .map(PermissionItem.fromMap)
              .toList();
          notifyListeners();
        }
      case 'accessibility_state':
        unawaited(refreshStatus());
    }
  }

  Future<void> refreshStatus() async {
    _permissions = await bridge.getPermissionsSnapshot();
    _voice = await bridge.getVoiceStatus();
    _vision = await bridge.getScreenVisionStatus();
    _aiConfig = await bridge.getAiConfig();
    await policy.load();
    notifyListeners();
  }

  Future<void> toggleSpeakReplies(bool enabled) async {
    _speakReplies = enabled;
    await bridge.putSetting('speak_replies', enabled ? '1' : '0');
    if (!enabled) await bridge.stopSpeaking();
    notifyListeners();
  }

  Future<void> setAutoExecuteRoutine(bool enabled) async {
    await policy.setAutoExecuteRoutine(enabled);
    notifyListeners();
  }

  Future<void> setMessagingPolicy(MessagingPolicy newPolicy) async {
    await policy.setMessagingPolicy(newPolicy);
    notifyListeners();
  }

  Future<void> setTrustedContacts(String raw) async {
    await policy.setTrustedContactsRaw(raw);
    notifyListeners();
  }

  Future<void> setSpeechLocale(String locale) async {
    _voice = await bridge.configureVoice(locale: locale);
    notifyListeners();
  }

  Future<void> requestPermission(String key) async {
    _permissions = await bridge.requestPermission(key);
    _voice = await bridge.getVoiceStatus();
    notifyListeners();
  }

  Future<void> dismissPermission(String key) async {
    await bridge.dismissPermissionForSession(key);
    _permissions = await bridge.getPermissionsSnapshot();
    notifyListeners();
  }

  Future<void> openPermissionSettings(String key) async {
    await bridge.openPermissionSettings(key);
  }

  Future<void> toggleScreenVision() async {
    if (_vision.active) {
      _vision = await bridge.stopScreenVision();
    } else {
      _vision = await bridge.requestScreenVisionConsent();
    }
    notifyListeners();
  }

  Future<void> saveGeminiApiKey(String key) async {
    _aiConfig = await bridge.saveGeminiApiKey(key);
    notifyListeners();
  }

  Future<void> setGeminiModel(String model) async {
    await bridge.setGeminiModel(model);
    _aiConfig = await bridge.getAiConfig();
    notifyListeners();
  }

  /// Tapping the Voice Orb handles listening, stopping, or barge-in without nagging loops.
  Future<void> handleMicButtonTap() async {
    if (_voice.phase == VoicePhase.listening) {
      await bridge.cancelListening();
      _voice = _voice.copyWith(phase: VoicePhase.idle, partialText: '', audioLevel: 0);
      notifyListeners();
      return;
    }

    if (_voice.phase == VoicePhase.speaking) {
      await bridge.stopSpeaking();
    }

    if (!_voice.micGranted) {
      final micItem = _permissions.where((p) => p.key == 'microphone').firstOrNull;
      if (micItem != null && !micItem.canAutoPrompt) {
        _appendLocalAssistant(
          'Microphone permission is missing. Open ${micItem.settingsHint.isEmpty ? 'App Info -> Permissions -> Microphone' : micItem.settingsHint} to enable it.',
          badge: 'Mic needed',
        );
        return;
      }
      _permissions = await bridge.requestPermission('microphone');
      _voice = await bridge.getVoiceStatus();
      notifyListeners();
      if (!_voice.micGranted) {
        final after = _permissions.where((p) => p.key == 'microphone').firstOrNull;
        _appendLocalAssistant(
          after?.isPermanentlyDenied == true
              ? 'Microphone permission is blocked in Android Settings. Open App Info -> Permissions -> Microphone.'
              : 'Microphone permission wasn\'t granted. Tap Microphone in Settings whenever you\'re ready.',
          badge: 'Mic needed',
        );
        return;
      }
    }

    _voice = _voice.copyWith(phase: VoicePhase.listening, partialText: '', audioLevel: 0.1);
    notifyListeners();

    final res = await bridge.startListening(locale: _voice.locale);
    _voice = _voice.copyWith(partialText: '', audioLevel: 0.0);
    if (res['ok'] == true) {
      final transcript = res['text']?.toString().trim() ?? '';
      if (transcript.isNotEmpty) {
        await submitUserMessage(transcript, fromVoice: true);
        return;
      }
    }
    final errCode = res['error_code']?.toString() ?? '';
    if (errCode != 'CANCELLED' && errCode != 'REPLACED') {
      final msg = res['error_message']?.toString() ?? 'Could not capture speech.';
      _appendLocalAssistant(msg, badge: 'Mic error');
    }
    _voice = _voice.copyWith(phase: VoicePhase.idle);
    notifyListeners();
  }

  Future<void> stopSpeaking() async {
    await bridge.stopSpeaking();
    if (_voice.phase == VoicePhase.speaking) {
      _voice = _voice.copyWith(phase: VoicePhase.idle);
      notifyListeners();
    }
  }

  /// Resolves an approval card once and locks its UI immediately to prevent loops.
  Future<void> resolveApproval(ApprovalRequest approval, {required bool approved}) async {
    if (!_resolvedApprovalIds.add(approval.id)) return;
    final idx = _messages.indexWhere((m) => m.approval?.id == approval.id);
    if (idx >= 0) {
      _messages[idx] = _messages[idx].copyWith(
        approvalDecision: approved ? 'approved' : 'cancelled',
      );
      notifyListeners();
    }

    if (!approved) {
      await scheduler.markTaskStatus(
        approval.taskId,
        TaskStatus.cancelled,
        stepLabel: 'Cancelled by user',
      );
      _appendLocalAssistant('Cancelled "${approval.title}".', badge: 'Cancelled');
      return;
    }

    if (approval.actionType == 'whatsapp_send') {
      final res = await bridge.executeWhatsAppMessage(
        contactName: approval.payload['contact_name']?.toString() ?? '',
        phoneNumber: approval.payload['phone_number']?.toString() ?? '',
        body: approval.payload['message']?.toString() ?? '',
        autoSendAuthorized: true,
      );
      final sent = res['verified_sent'] == true;
      await scheduler.markTaskStatus(
        approval.taskId,
        sent ? TaskStatus.completed : TaskStatus.waiting,
        summary: res['reason']?.toString(),
        stepLabel: sent ? 'Verified sent' : 'Chat opened — tap Send manually',
        verificationNote: res['status']?.toString() ?? '',
        progress: sent ? 1.0 : 0.75,
      );
      _appendLocalAssistant(
        res['reason']?.toString() ?? 'WhatsApp action finished.',
        badge: sent ? 'Verified sent' : 'Draft ready',
      );
    }
  }

  Future<void> verifyExportNow(int sinceEpochMs) async {
    final result = await tools.dispatch('verify_recent_export', {'since_epoch_ms': sinceEpochMs});
    _appendLocalAssistant(
      result.payload['reason']?.toString() ?? 'Checked recent exports.',
      badge: result.statusBadge,
    );
  }

  /// Main entry point for every typed or spoken user command.
  Future<void> submitUserMessage(String rawText, {bool fromVoice = false}) async {
    final text = rawText.trim();
    if (text.isEmpty || _busy) return;

    await _appendUser(text);
    _busy = true;
    _voice = _voice.copyWith(phase: VoicePhase.thinking, detail: 'Working...');
    notifyListeners();

    try {
      if (!_aiConfig.hasGeminiKey) {
        await _handleDirectLocalCommand(text, fromVoice: fromVoice);
        return;
      }
      await _handleGeminiTurn(text, fromVoice: fromVoice);
    } catch (e) {
      await _appendPersistedAssistant(
        'Action failed: $e',
        badge: 'Error',
        speak: fromVoice && _speakReplies,
      );
    } finally {
      _busy = false;
      if (_voice.phase == VoicePhase.thinking) {
        _voice = _voice.copyWith(phase: VoicePhase.idle, detail: '');
      }
      notifyListeners();
    }
  }

  Future<void> _handleGeminiTurn(String text, {required bool fromVoice}) async {
    final memories = await bridge.searchMemories('', limit: 15);
    final storefront = (await bridge.getSetting('business_storefront_url')) ?? '';
    final systemPrompt = _buildSystemInstruction(memories, storefront);

    final history = _messages
        .where((m) => m.id != 'welcome' && (m.role == 'user' || m.role == 'assistant'))
        .toList();
    final recent = history.length > 14 ? history.sublist(history.length - 14) : history;
    final contents = <Map<String, dynamic>>[
      for (final m in recent)
        {
          'role': m.role == 'assistant' ? 'model' : 'user',
          'parts': [
            {'text': m.content},
          ],
        },
    ];

    final lower = text.toLowerCase();
    // Attach live MediaProjection frame whenever Screen Vision is active, except
    // for trivial greetings/thanks where pixels add no value.
    final isTrivial = RegExp(r'^(hi|hello|hey|thanks|thank you|ok|okay|bye|నమస్కారం|ధన్యవాదాలు)[.! ]*$')
        .hasMatch(lower);
    final attachFrame = _vision.active && !isTrivial;

    String? finalText;
    String? badge;
    String? lastToolSummary;
    bool anyToolFailed = false;
    ApprovalRequest? pendingApproval;
    int? verifyExportSince;

    for (var step = 0; step < 8; step++) {
      final response = await bridge.aiGenerateWithTools(
        model: _aiConfig.model,
        systemInstruction: systemPrompt,
        contentsJson: jsonEncode(contents),
        toolsJson: tools.declarationsJson(),
        attachScreenFrame: attachFrame && step == 0,
      );

      if (response['ok'] != true) {
        finalText = response['error_message']?.toString() ?? 'Request failed.';
        badge = response['error_code']?.toString();
        break;
      }

      final rawJson = response['raw_json']?.toString() ?? '{}';
      final parsed = jsonDecode(rawJson) as Map<String, dynamic>;
      final candidates = (parsed['candidates'] as List?) ?? [];
      if (candidates.isEmpty) {
        finalText = 'No response returned. Please try rephrasing.';
        break;
      }
      final content = (candidates.first as Map)['content'] as Map<String, dynamic>?;
      final parts = (content?['parts'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];

      final calls = parts.where((p) => p['functionCall'] is Map).toList();
      if (calls.isEmpty) {
        final texts = parts
            .map((p) => p['text']?.toString())
            .whereType<String>()
            .where((s) => s.trim().isNotEmpty)
            .toList();
        finalText = texts.join('\n').trim();
        break;
      }

      contents.add({'role': 'model', 'parts': parts});
      final responseParts = <Map<String, dynamic>>[];

      for (final part in calls) {
        final fc = part['functionCall'] as Map<String, dynamic>;
        final name = fc['name']?.toString() ?? '';
        final args = (fc['args'] as Map?)?.map((k, v) => MapEntry(k.toString(), v)) ?? {};
        final dispatch = await tools.dispatch(name, args);
        if (dispatch.payload['ok'] == false) anyToolFailed = true;
        final reason = dispatch.payload['reason']?.toString();
        if (reason != null && reason.isNotEmpty) lastToolSummary = reason;
        if (dispatch.statusBadge != null) badge = dispatch.statusBadge;
        if (dispatch.approval != null) pendingApproval = dispatch.approval;
        if (dispatch.verifyExportSinceMs != null) verifyExportSince = dispatch.verifyExportSinceMs;
        responseParts.add({
          'functionResponse': {
            'name': name,
            'response': dispatch.payload,
          },
        });
      }
      contents.add({'role': 'user', 'parts': responseParts});
    }

    final outputText = (finalText != null && finalText.isNotEmpty)
        ? finalText
        : lastToolSummary ??
            (anyToolFailed
                ? 'One or more steps failed before finishing.'
                : 'Reached the maximum step limit before completing every step.');

    await _appendPersistedAssistant(
      outputText,
      badge: badge ?? (anyToolFailed ? 'Partial / failed' : null),
      approval: pendingApproval,
      verifyExportSinceMs: verifyExportSince,
      speak: fromVoice && _speakReplies,
    );
  }

  /// Direct English, Telugu, and Tenglish execution when no Gemini key is active.
  Future<void> _handleDirectLocalCommand(String text, {required bool fromVoice}) async {
    final lower = text.toLowerCase();

    // Creative external tools — NEVER substitute internal generator.
    if (lower.contains('canva') || text.contains('కాన్వా')) {
      final res = await tools.dispatch('open_canva_workflow', {'brief': text});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked Canva.',
        badge: res.statusBadge,
        verifyExportSinceMs: res.verifyExportSinceMs,
        speak: fromVoice && _speakReplies,
      );
      return;
    }
    if (lower.contains('google flow') || lower.contains('labs.google') || text.contains('గూగుల్ ఫ్లో')) {
      final res = await tools.dispatch('open_google_flow_workflow', {'prompt': text});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked Google Flow.',
        badge: res.statusBadge,
        verifyExportSinceMs: res.verifyExportSinceMs,
        speak: fromVoice && _speakReplies,
      );
      return;
    }
    if (lower.contains('capcut') || text.contains('క్యాప్')) {
      final res = await tools.dispatch('open_capcut_workflow', {'brief': text});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked CapCut.',
        badge: res.statusBadge,
        verifyExportSinceMs: res.verifyExportSinceMs,
        speak: fromVoice && _speakReplies,
      );
      return;
    }
    if (lower.contains('muse') || text.contains('మ్యూజ్')) {
      final res = await tools.dispatch('open_muse_workflow', {'prompt': text});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked Muse.',
        badge: res.statusBadge,
        speak: fromVoice && _speakReplies,
      );
      return;
    }

    // Navigation & scroll (English, Telugu, Tenglish).
    if (lower == 'back' || lower == 'go back' || text.contains('వెనక్కి') || lower.contains('venakki')) {
      final res = await tools.dispatch('navigate_device', {'action': 'back'});
      await _appendPersistedAssistant(
        res.payload['ok'] == true ? 'Went back.' : (res.payload['reason']?.toString() ?? 'Could not navigate back.'),
        badge: res.statusBadge,
        speak: fromVoice && _speakReplies,
      );
      return;
    }
    if (lower == 'home' || lower == 'go home' || text.contains('హోమ్')) {
      final res = await tools.dispatch('navigate_device', {'action': 'home'});
      await _appendPersistedAssistant(
        res.payload['ok'] == true ? 'Returned home.' : (res.payload['reason']?.toString() ?? 'Could not go home.'),
        badge: res.statusBadge,
        speak: fromVoice && _speakReplies,
      );
      return;
    }
    if (lower.contains('scroll down') || text.contains('కిందకు') || lower.contains('kindaku')) {
      final res = await tools.dispatch('scroll_screen', {'direction': 'forward'});
      await _appendPersistedAssistant(
        res.payload['verified'] == true ? 'Scrolled down.' : (res.payload['reason']?.toString() ?? 'Could not scroll.'),
        badge: res.statusBadge,
        speak: fromVoice && _speakReplies,
      );
      return;
    }
    if (lower.contains('scroll up') || text.contains('పైకి') || lower.contains('paiki')) {
      final res = await tools.dispatch('scroll_screen', {'direction': 'backward'});
      await _appendPersistedAssistant(
        res.payload['verified'] == true ? 'Scrolled up.' : (res.payload['reason']?.toString() ?? 'Could not scroll.'),
        badge: res.statusBadge,
        speak: fromVoice && _speakReplies,
      );
      return;
    }

    // Simple open app / search / play media.
    final openMatch = RegExp(r'^(?:open|launch)\s+(.+)$', caseSensitive: false).firstMatch(text);
    if (openMatch != null) {
      final target = openMatch.group(1)!.trim();
      final res = await tools.dispatch('open_app', {'app_name': target});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Tried opening $target.',
        badge: res.statusBadge,
        speak: fromVoice && _speakReplies,
      );
      return;
    }
    final searchMatch = RegExp(r'^(?:search(?:\s+for)?|google)\s+(.+)$', caseSensitive: false).firstMatch(text);
    if (searchMatch != null) {
      final q = searchMatch.group(1)!.trim();
      final res = await tools.dispatch('search_web', {'query': q});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Opened search.',
        badge: res.statusBadge,
        speak: fromVoice && _speakReplies,
      );
      return;
    }
    final playMatch = RegExp(r'^play\s+(.+)$', caseSensitive: false).firstMatch(text);
    if (playMatch != null) {
      final q = playMatch.group(1)!.trim();
      final res = await tools.dispatch('play_media', {'query': q});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Opened media search.',
        badge: res.statusBadge,
        speak: fromVoice && _speakReplies,
      );
      return;
    }

    if (lower.contains('status') || lower.contains('permission') || text.contains('స్థితి')) {
      await _appendPersistedAssistant(
        'Permissions: $grantedPermissionCount granted, $missingPermissionCount missing, $restrictedPermissionCount restricted. Screen Vision: ${_vision.active ? 'Sharing' : 'Off'}. Active tasks: ${scheduler.activeTasks.length}.',
        badge: 'Live status',
        speak: fromVoice && _speakReplies,
      );
      return;
    }

    await _appendPersistedAssistant(
      'I can directly open apps, search, play media, scroll, navigate, and launch Canva, Google Flow, CapCut, or Muse right now. Add your Gemini API key in Settings for full natural English & Telugu reasoning.',
      badge: 'Offline mode',
      speak: fromVoice && _speakReplies,
    );
  }

  String _buildSystemInstruction(List<Map<String, dynamic>> memories, String storefrontUrl) {
    final memLines = memories
        .map((m) => '- ${m['key_name']}: ${m['content']}')
        .join('\n');
    return '''
You are JARVIS X, a decisive, reliable personal Android AI assistant with a calm Muse-inspired tone.
Language rules:
- Understand English, Telugu Unicode (తెలుగు), and Tenglish (Romanized Telugu) seamlessly (e.g., teruvu=open, pampu=send, chudu=look/check, venakki=back, kindaku=down, paiki=up, vethuku=search, aapu=stop).
- Reply briefly (1-3 clear sentences) in the same language style the user used.
Execution & no-nagging rules:
- When given a goal, plan and execute ALL steps end-to-end (open -> inspect -> type/click/scroll -> verify), not just opening an app.
- Execute low-risk routine commands (open app, navigate, search, play media, inspect authorized screen, launch Canva/Flow/CapCut/Muse) immediately without asking "should I proceed?".
- Only ask for confirmation when a tool returns `AWAITING_USER_APPROVAL` or when genuine ambiguity exists (e.g. multiple matching contacts).
- When Canva, Google Flow, CapCut, or Muse is requested, ALWAYS use its matching external tool. NEVER substitute an internal generator.
- Use `fetch_product_details` or `get_latest_product` so Canva and CapCut receive real product info and real product photographs.
- Report truthfully: never claim a message was sent, a button worked, or a file was exported unless the tool explicitly returned `verified: true` or `verified_sent: true`.
- Never repeatedly ask for a permission that is already granted.
Current live state:
- Screen Vision active: ${_vision.active}
- Routine auto-execute: ${policy.autoExecuteRoutine}
- Messaging policy: ${policy.messagingPolicy.wire}
- Storefront URL: ${storefrontUrl.isEmpty ? 'not set' : storefrontUrl}
Saved user memories:
${memLines.isEmpty ? '(none yet)' : memLines}
''';
  }

  Future<void> _appendUser(String text) async {
    final id = await bridge.insertMessage(_conversationId, 'user', text);
    _messages.add(
      ChatMessage(
        id: id.isEmpty ? 'u_${DateTime.now().millisecondsSinceEpoch}' : id,
        role: 'user',
        content: text,
        createdAt: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    notifyListeners();
  }

  Future<void> _appendPersistedAssistant(
    String text, {
    String? badge,
    ApprovalRequest? approval,
    int? verifyExportSinceMs,
    bool speak = false,
  }) async {
    final id = await bridge.insertMessage(_conversationId, 'assistant', text);
    _messages.add(
      ChatMessage(
        id: id.isEmpty ? 'a_${DateTime.now().millisecondsSinceEpoch}' : id,
        role: 'assistant',
        content: text,
        createdAt: DateTime.now().toUtc().toIso8601String(),
        statusBadge: badge,
        approval: approval,
        verifyExportSinceMs: verifyExportSinceMs,
      ),
    );
    notifyListeners();
    if (speak) {
      await bridge.speak(text);
    }
  }

  void _appendLocalAssistant(String text, {String? badge}) {
    _messages.add(
      ChatMessage(
        id: 'local_${DateTime.now().millisecondsSinceEpoch}',
        role: 'assistant',
        content: text,
        createdAt: DateTime.now().toUtc().toIso8601String(),
        statusBadge: badge,
      ),
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    scheduler.removeListener(notifyListeners);
    scheduler.dispose();
    super.dispose();
  }
}
