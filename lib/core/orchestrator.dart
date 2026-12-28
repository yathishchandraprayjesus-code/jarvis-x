import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'native_bridge.dart';
import 'resource_scheduler.dart';
import 'tool_registry.dart';

/// Central Assistant Orchestrator.
///
/// Replaces brittle English regex shortcuts with structured Gemini function
/// calling supporting English, Telugu (te-IN Unicode), and Tenglish, plus
/// honest offline capabilities when no API key is saved.
class AssistantOrchestrator extends ChangeNotifier {
  AssistantOrchestrator({required this.bridge}) {
    scheduler = ResourceScheduler(bridge);
    tools = JarvisToolRegistry(bridge: bridge, scheduler: scheduler);
    scheduler.addListener(notifyListeners);
  }

  final JarvisBridge bridge;
  late final ResourceScheduler scheduler;
  late final JarvisToolRegistry tools;

  StreamSubscription<Map<String, dynamic>>? _eventSub;
  String _conversationId = 'conv_main';
  final List<ChatMessage> _messages = [];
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
              'Hi, I\'m JARVIS X. Ask me anything in English or Telugu, tap the mic to talk, or share your screen when you want me to see what\'s open.',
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
    notifyListeners();
  }

  Future<void> toggleSpeakReplies(bool enabled) async {
    _speakReplies = enabled;
    await bridge.putSetting('speak_replies', enabled ? '1' : '0');
    if (!enabled) await bridge.stopSpeaking();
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

  /// Tapping the Voice Orb handles listening, stopping, or barge-in cleanly.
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
      _permissions = await bridge.requestPermission('microphone');
      _voice = await bridge.getVoiceStatus();
      notifyListeners();
      if (!_voice.micGranted) {
        final micItem = _permissions.where((p) => p.key == 'microphone').firstOrNull;
        _appendLocalAssistant(
          micItem?.isPermanentlyDenied == true
              ? 'Microphone permission is blocked in Android Settings. Open Settings -> Apps -> JARVIS X -> Permissions to enable it.'
              : 'Allow Microphone permission when prompted so you can talk to JARVIS X.',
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

  Future<void> resolveApproval(ApprovalRequest approval, {required bool approved}) async {
    if (!approved) {
      await scheduler.markTaskStatus(
        approval.taskId,
        TaskStatus.cancelled,
        stepLabel: 'Declined by user',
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
        stepLabel: sent ? 'Verified sent' : 'Awaiting manual send in WhatsApp',
        verificationNote: res['status']?.toString() ?? '',
        progress: sent ? 1.0 : 0.7,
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

  /// Main entry point for every user message (typed or spoken).
  Future<void> submitUserMessage(String rawText, {bool fromVoice = false}) async {
    final text = rawText.trim();
    if (text.isEmpty || _busy) return;

    await _appendUser(text);
    _busy = true;
    _voice = _voice.copyWith(phase: VoicePhase.thinking, detail: 'Thinking...');
    notifyListeners();

    try {
      if (!_aiConfig.hasGeminiKey) {
        await _handleOfflineTurn(text, fromVoice: fromVoice);
        return;
      }
      await _handleGeminiTurn(text, fromVoice: fromVoice);
    } catch (e) {
      await _appendPersistedAssistant(
        'Something went wrong: $e',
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
    final wantsScreenVision = _vision.active &&
        (lower.contains('screen') ||
            lower.contains('look at') ||
            lower.contains('see this') ||
            lower.contains('స్క్రీన్') ||
            lower.contains('చూడు') ||
            lower.contains('chudu'));

    String? finalText;
    String? badge;
    ApprovalRequest? pendingApproval;
    int? verifyExportSince;

    for (var step = 0; step < 5; step++) {
      final response = await bridge.aiGenerateWithTools(
        model: _aiConfig.model,
        systemInstruction: systemPrompt,
        contentsJson: jsonEncode(contents),
        toolsJson: tools.declarationsJson(),
        attachScreenFrame: wantsScreenVision && step == 0,
      );

      if (response['ok'] != true) {
        finalText = response['error_message']?.toString() ?? 'Gemini request failed.';
        badge = response['error_code']?.toString();
        break;
      }

      final rawJson = response['raw_json']?.toString() ?? '{}';
      final parsed = jsonDecode(rawJson) as Map<String, dynamic>;
      final candidates = (parsed['candidates'] as List?) ?? [];
      if (candidates.isEmpty) {
        finalText = 'No response returned by the model. Please try rephrasing.';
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

    await _appendPersistedAssistant(
      (finalText == null || finalText.isEmpty)
          ? 'Done checking your request. Let me know what you want to do next.'
          : finalText,
      badge: badge,
      approval: pendingApproval,
      verifyExportSinceMs: verifyExportSince,
      speak: fromVoice && _speakReplies,
    );
  }

  /// Honest no-key mode: handles clear direct local device actions without
  /// pretending to have full LLM reasoning.
  Future<void> _handleOfflineTurn(String text, {required bool fromVoice}) async {
    final lower = text.toLowerCase();

    // Enforce explicit creative-tool routing even offline — NEVER substitute local generator!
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
    if (lower.contains('status') || lower.contains('permission') || lower.contains('స్థితి')) {
      final readyCount = _permissions.where((p) => p.isReady || p.isPartial).length;
      final activeCount = scheduler.activeTasks.length;
      await _appendPersistedAssistant(
        'Permissions ready: $readyCount/${_permissions.length}. Screen Vision: ${_vision.active ? 'Sharing' : 'Off'}. Active tasks: $activeCount. Add your Gemini API key in Settings for full English & Telugu natural-language control.',
        badge: 'Offline status',
        speak: fromVoice && _speakReplies,
      );
      return;
    }

    await _appendPersistedAssistant(
      'I\'m currently in offline mode. Add your Google Gemini API key in Settings for full English & Telugu understanding, multi-step planning, and screen vision analysis. Direct Canva, Google Flow, and CapCut launches still work right now.',
      badge: 'API key needed',
      speak: fromVoice && _speakReplies,
    );
  }

  String _buildSystemInstruction(List<Map<String, dynamic>> memories, String storefrontUrl) {
    final memLines = memories
        .map((m) => '- ${m['key_name']}: ${m['content']}')
        .join('\n');
    return '''
You are JARVIS X, a calm, concise, deeply reliable personal Android AI assistant inspired by Muse UX.
Language rules:
- Understand English, Telugu Unicode (తెలుగు), and Tenglish (Romanized Telugu) seamlessly.
- Reply in the same language style the user used, clearly and concisely (1-3 sentences when possible).
Truthfulness & automation rules:
- Opening an app is NEVER task completion. Always explain what was actually verified vs what still needs user action.
- For Canva, Google Flow, or CapCut requests, ALWAYS use the matching external tool (`open_canva_workflow`, `open_google_flow_workflow`, `open_capcut_workflow`). NEVER substitute an internal generator.
- When a storefront URL exists, call `fetch_product_details` to use real product info & real product photo before launching Canva.
- For WhatsApp messages, look up the contact with `resolve_contact` (supports Telugu & English names) and call `send_whatsapp_message` (non-trusted contacts will automatically pause for user approval).
- Never claim a message was sent or a file was exported unless the tool explicitly returned verified confirmation.
- Never ask for permissions that are already granted; check `get_device_status` when unsure.
Current state:
- Screen Vision sharing active: ${_vision.active}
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
