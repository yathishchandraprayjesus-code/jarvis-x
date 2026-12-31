import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'authorization_policy.dart';
import 'business_workspace.dart';
import 'delegation_engine.dart';
import 'evolution_engine.dart';
import 'models.dart';
import 'native_bridge.dart';
import 'proactive_monitor.dart';
import 'resource_scheduler.dart';
import 'tool_registry.dart';

/// Central Assistant Orchestrator (preserves AiHttpBridge.kt untouched).
///
/// Unifies natural English/Telugu/Tenglish conversation, continuous Voice Call
/// mode, phone-native AI-to-AI orchestration, GRACE OF LORD autonomous marketing
/// delegation, EvolutionEngine self-diagnosis/learning, proactive health
/// monitoring, and persistent approvals.
class AssistantOrchestrator extends ChangeNotifier {
  AssistantOrchestrator({required this.bridge}) {
    scheduler = ResourceScheduler(bridge);
    policy = AuthorizationPolicy(bridge);
    delegation = DelegationEngine(bridge);
    business = BusinessWorkspace(bridge);
    evolution = EvolutionEngine(bridge);
    tools = JarvisToolRegistry(
      bridge: bridge,
      scheduler: scheduler,
      policy: policy,
      delegation: delegation,
      business: business,
      evolution: evolution,
    );
    scheduler.addListener(_safeNotify);
    delegation.addListener(_safeNotify);
    business.addListener(_safeNotify);
    evolution.addListener(_safeNotify);
    _registerRecoveryHandlers();
  }

  void _registerRecoveryHandlers() {
    scheduler.registerRecoveryHandler('audit_storefront', (task) {
      return (token, update) async {
        final url = task.recoveryPayload['url']?.toString() ?? business.storefrontUrl;
        update(0.35, 'Auditing $url...');
        final res = await bridge.auditFourthwallStorefront(url);
        return TaskExecutionOutcome(
          status: res['ok'] == true ? TaskStatus.completed : TaskStatus.failed,
          summary: res['reason']?.toString() ?? '',
          stepLabel: res['ok'] == true ? 'Storefront audited' : 'Audit failed',
          errorMessage: res['ok'] == true ? '' : (res['reason']?.toString() ?? 'Audit failed'),
        );
      };
    });
    scheduler.registerRecoveryHandler('discover_ai_apps', (_) {
      return (token, update) async {
        update(0.4, 'Scanning AI & creative apps...');
        final apps = await bridge.discoverAiApps();
        _aiApps = apps;
        _safeNotify();
        return TaskExecutionOutcome(
          status: TaskStatus.completed,
          summary: 'Found ${apps.where((a) => a['installed'] == true).length} installed AI app(s).',
          stepLabel: 'Apps synced',
        );
      };
    });
    scheduler.registerRecoveryHandler('pc_status', (_) {
      return (token, update) async {
        update(0.4, 'Checking Windows PC Companion...');
        final res = await bridge.pcCommand(action: 'system_status');
        return TaskExecutionOutcome(
          status: res['ok'] == true ? TaskStatus.completed : TaskStatus.failed,
          summary: res['reason']?.toString() ?? (res['ok'] == true ? 'PC online' : 'PC offline'),
          stepLabel: res['ok'] == true ? 'PC online' : 'PC unreachable',
          errorMessage: res['ok'] == true ? '' : (res['reason']?.toString() ?? 'PC unreachable'),
        );
      };
    });
  }

  final JarvisBridge bridge;
  late final ResourceScheduler scheduler;
  late final AuthorizationPolicy policy;
  late final DelegationEngine delegation;
  late final BusinessWorkspace business;
  late final EvolutionEngine evolution;
  late final JarvisToolRegistry tools;

  StreamSubscription<Map<String, dynamic>>? _eventSub;
  String _conversationId = 'conv_main';
  final List<ChatMessage> _messages = [];
  final Set<String> _resolvedApprovalIds = {};
  List<PermissionItem> _permissions = [];
  List<Map<String, dynamic>> _aiApps = [];
  List<Map<String, dynamic>> _automations = [];
  VoiceStatus _voice = const VoiceStatus();
  ScreenVisionStatus _vision = const ScreenVisionStatus();
  AiConfigStatus _aiConfig = const AiConfigStatus();
  bool _busy = false;
  bool _speakReplies = true;
  bool _voiceCallMode = false;
  bool _disposed = false;

  List<ChatMessage> get messages => List.unmodifiable(_messages);
  List<PermissionItem> get permissions => List.unmodifiable(_permissions);
  List<Map<String, dynamic>> get aiApps => List.unmodifiable(_aiApps);
  List<Map<String, dynamic>> get automations => List.unmodifiable(_automations);
  VoiceStatus get voice => _voice;
  ScreenVisionStatus get vision => _vision;
  AiConfigStatus get aiConfig => _aiConfig;
  bool get isBusy => _busy;
  bool get speakReplies => _speakReplies;
  bool get voiceCallMode => _voiceCallMode;

  int get grantedPermissionCount =>
      _permissions.where((p) => p.effectiveBucket == 'granted').length;
  int get restrictedPermissionCount =>
      _permissions.where((p) => p.effectiveBucket == 'restricted').length;
  int get missingPermissionCount =>
      _permissions.where((p) => p.effectiveBucket == 'missing').length;

  List<ProactiveAlert> get alerts => ProactiveMonitor.evaluate(
        tasks: scheduler.tasks,
        permissions: _permissions,
        voice: _voice,
        aiConfig: _aiConfig,
        monitors: business.monitors,
      );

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
              'Hi, I\'m JARVIS X. Give me one goal in English or Telugu — I\'ll plan, run the real apps, verify results, and keep you updated.',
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
      bridge.listResolvedApprovalIds(),
      bridge.discoverAiApps(),
      bridge.listAutomations(limit: 30),
      policy.load(),
      scheduler.loadPersisted(),
      delegation.loadPersisted(),
      business.load(),
      evolution.load(),
    ]);
    _permissions = results[0] as List<PermissionItem>;
    _voice = results[1] as VoiceStatus;
    _vision = results[2] as ScreenVisionStatus;
    _aiConfig = results[3] as AiConfigStatus;
    _speakReplies = (results[4] as String?) != '0';
    _resolvedApprovalIds.addAll(results[5] as List<String>);
    _aiApps = results[6] as List<Map<String, dynamic>>;
    _automations = results[7] as List<Map<String, dynamic>>;
    _safeNotify();
  }

  void _handleNativeEvent(Map<String, dynamic> event) {
    final type = event['type']?.toString();
    switch (type) {
      case 'voice_state':
        final prevPhase = _voice.phase;
        _voice = VoiceStatus.fromMap(event, previous: _voice);
        _safeNotify();
        // Continuous Voice Call Mode: once TTS finishes or errors, gently re-arm mic (no silent hang).
        if (_voiceCallMode &&
            (prevPhase == VoicePhase.speaking && _voice.phase == VoicePhase.idle ||
                prevPhase == VoicePhase.speaking && _voice.phase == VoicePhase.error) &&
            !_busy &&
            !_disposed) {
          unawaited(Future<void>.delayed(const Duration(milliseconds: 260), () {
            if (_voiceCallMode && !_busy && _voice.phase != VoicePhase.listening && !_disposed) {
              unawaited(handleMicButtonTap());
            }
          }));
        }
      case 'voice_level':
        final level = (event['level'] as num?)?.toDouble() ?? 0.0;
        _voice = _voice.copyWith(audioLevel: level);
        _safeNotify();
      case 'voice_partial':
        _voice = _voice.copyWith(partialText: event['text']?.toString() ?? '');
        _safeNotify();
      case 'tts_ready':
        _voice = _voice.copyWith(
          ttsReady: true,
          ttsTeluguStatus: event['telugu_status']?.toString(),
        );
        _safeNotify();
      case 'speech_notice':
        _appendLocalAssistant(
          event['message']?.toString() ?? 'Speech notice.',
          badge: 'Voice pack',
        );
      case 'screen_vision_state':
        _vision = ScreenVisionStatus.fromMap(event);
        _safeNotify();
      case 'permissions_changed':
        final raw = event['permissions'];
        if (raw is List) {
          final updated = raw
              .whereType<Map<Object?, Object?>>()
              .map(PermissionItem.fromMap)
              .toList();
          _permissions = updated;
          // Auto-resume any task waiting for a permission that just flipped to granted/bound.
          for (final perm in updated) {
            if (perm.isReady) {
              unawaited(scheduler.resumeWaitingForPermission(perm.key));
            }
          }
          _safeNotify();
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
    _aiApps = await bridge.discoverAiApps();
    _automations = await bridge.listAutomations(limit: 30);
    await policy.load();
    await business.load();
    _safeNotify();
  }

  Future<void> toggleVoiceCallMode() async {
    _voiceCallMode = !_voiceCallMode;
    _safeNotify();
    if (_voiceCallMode) {
      await handleMicButtonTap();
    } else {
      await bridge.cancelListening();
      await bridge.stopSpeaking();
      _voice = _voice.copyWith(phase: VoicePhase.idle, partialText: '', audioLevel: 0);
      _safeNotify();
    }
  }

  Future<void> toggleSpeakReplies(bool enabled) async {
    _speakReplies = enabled;
    await bridge.putSetting('speak_replies', enabled ? '1' : '0');
    if (!enabled) await bridge.stopSpeaking();
    _safeNotify();
  }

  Future<void> setAutoExecuteRoutine(bool enabled) async {
    await policy.setAutoExecuteRoutine(enabled);
    _safeNotify();
  }

  Future<void> setMessagingPolicy(MessagingPolicy newPolicy) async {
    await policy.setMessagingPolicy(newPolicy);
    _safeNotify();
  }

  Future<void> setTrustedContacts(String raw) async {
    await policy.setTrustedContactsRaw(raw);
    _safeNotify();
  }

  Future<void> setSpeechLocale(String locale) async {
    _voice = await bridge.configureVoice(locale: locale);
    _safeNotify();
  }

  Future<void> requestPermission(String key) async {
    _permissions = await bridge.requestPermission(key);
    _voice = await bridge.getVoiceStatus();
    _safeNotify();
  }

  Future<void> dismissPermission(String key) async {
    await bridge.dismissPermissionForSession(key);
    _permissions = await bridge.getPermissionsSnapshot();
    _safeNotify();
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
    _safeNotify();
  }

  Future<void> setGeminiModel(String model) async {
    await bridge.setGeminiModel(model);
    _aiConfig = await bridge.getAiConfig();
    _safeNotify();
  }

  Future<void> handleMicButtonTap() async {
    if (_voice.phase == VoicePhase.listening) {
      _voiceCallMode = false;
      await bridge.cancelListening();
      _voice = _voice.copyWith(phase: VoicePhase.idle, partialText: '', audioLevel: 0);
      _safeNotify();
      return;
    }

    if (_voice.phase == VoicePhase.speaking) {
      await bridge.stopSpeaking();
    }

    if (!_voice.micGranted) {
      final micItem = _permissions.where((p) => p.key == 'microphone').firstOrNull;
      if (micItem != null && !micItem.canAutoPrompt) {
        _voiceCallMode = false;
        _appendLocalAssistant(
          'Microphone permission is missing. Open ${micItem.settingsHint.isEmpty ? 'App Info -> Permissions -> Microphone' : micItem.settingsHint}.',
          badge: 'Mic needed',
        );
        return;
      }
      _permissions = await bridge.requestPermission('microphone');
      _voice = await bridge.getVoiceStatus();
      _safeNotify();
      if (!_voice.micGranted) {
        _voiceCallMode = false;
        final after = _permissions.where((p) => p.key == 'microphone').firstOrNull;
        _appendLocalAssistant(
          after?.isPermanentlyDenied == true
              ? 'Microphone permission is blocked in Android Settings. Open App Info -> Permissions -> Microphone.'
              : 'Microphone permission wasn\'t granted. Enable it in Settings whenever ready.',
          badge: 'Mic needed',
        );
        return;
      }
    }

    _voice = _voice.copyWith(phase: VoicePhase.listening, partialText: '', audioLevel: 0.1);
    _safeNotify();

    final res = await bridge.startListening(locale: _voice.locale);
    _voice = _voice.copyWith(partialText: '', audioLevel: 0.0);
    if (res['ok'] == true) {
      final transcript = res['text']?.toString().trim() ?? '';
      if (transcript.isNotEmpty) {
        final low = transcript.toLowerCase();
        if (_voiceCallMode &&
            (low == 'stop' ||
                low == 'stop listening' ||
                low == 'bye' ||
                low == 'cancel' ||
                low == 'end call' ||
                transcript.contains('ఆపు') ||
                transcript.contains('ఆపేయ్') ||
                transcript.contains('బంద్ చెయ్'))) {
          _voiceCallMode = false;
          _voice = _voice.copyWith(phase: VoicePhase.idle);
          _appendLocalAssistant('Voice call ended.', badge: 'Ended');
          return;
        }
        await submitUserMessage(transcript, fromVoice: true);
        return;
      }
    }
    final errCode = res['error_code']?.toString() ?? '';
    if (errCode != 'CANCELLED' && errCode != 'REPLACED') {
      _voiceCallMode = false;
      final msg = res['error_message']?.toString() ?? 'Could not capture speech.';
      _appendLocalAssistant(msg, badge: 'Mic error');
    }
    _voice = _voice.copyWith(phase: VoicePhase.idle);
    _safeNotify();
  }

  Future<void> stopSpeaking() async {
    _voiceCallMode = false;
    await bridge.stopSpeaking();
    if (_voice.phase == VoicePhase.speaking) {
      _voice = _voice.copyWith(phase: VoicePhase.idle);
      _safeNotify();
    }
  }

  Future<void> resolveApproval(ApprovalRequest approval, {required bool approved}) async {
    if (!_resolvedApprovalIds.add(approval.id)) return;
    final idx = _messages.indexWhere((m) => m.approval?.id == approval.id);
    if (idx >= 0) {
      _messages[idx] = _messages[idx].copyWith(
        approvalDecision: approved ? 'approved' : 'cancelled',
      );
      _safeNotify();
    }

    await bridge.upsertApproval(
      id: approval.id,
      taskId: approval.taskId,
      title: approval.title,
      reason: approval.description,
      status: approved ? 'APPROVED' : 'CANCELLED',
    );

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

  Future<void> runGraceOfLordWorkflow({bool includeVideo = false}) async {
    await submitUserMessage(
      includeVideo
          ? 'Prepare today\'s GRACE OF LORD marketing with video'
          : 'Prepare today\'s GRACE OF LORD marketing',
    );
  }

  Future<void> submitUserMessage(String rawText, {bool fromVoice = false}) async {
    final text = rawText.trim();
    if (text.isEmpty || _busy) return;

    await _appendUser(text);
    _busy = true;
    _voice = _voice.copyWith(phase: VoicePhase.thinking, detail: 'Working...');
    _safeNotify();

    try {
      if (!_aiConfig.configured) {
        await _handleDirectLocalCommand(text, fromVoice: fromVoice);
        return;
      }
      await _handleGeminiTurn(text, fromVoice: fromVoice);
    } catch (e) {
      await _appendPersistedAssistant(
        'Action failed: $e',
        badge: 'Error',
        speak: (fromVoice || _voiceCallMode) && _speakReplies,
      );
    } finally {
      _busy = false;
      if (_voice.phase == VoicePhase.thinking) {
        _voice = _voice.copyWith(phase: VoicePhase.idle, detail: '');
      }
      _safeNotify();
    }
  }

  Future<void> _handleGeminiTurn(String text, {required bool fromVoice}) async {
    final memories = await bridge.searchMemories('', limit: 15);
    final systemPrompt = _buildSystemInstruction(memories, business.storefrontUrl);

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
      speak: (fromVoice || _voiceCallMode) && _speakReplies,
    );
  }

  Future<void> _handleDirectLocalCommand(
    String text, {
    required bool fromVoice,
    bool allowAutomations = true,
  }) async {
    final lower = text.toLowerCase();
    final shouldSpeak = (fromVoice || _voiceCallMode) && _speakReplies;

    if (allowAutomations &&
        (lower == 'run automations' ||
            lower == 'run my automations' ||
            lower == 'run scheduled tasks' ||
            lower == 'execute automations')) {
      _automations = await bridge.listAutomations(limit: 30);
      final active = _automations.where((a) {
        final flag = a['is_active'];
        return flag == 1 || flag == true || flag == '1';
      }).toList();
      if (active.isEmpty) {
        await _appendPersistedAssistant(
          'No active saved automations found.',
          badge: 'No automations',
          speak: shouldSpeak,
        );
        return;
      }
      final ran = <String>[];
      for (final a in active) {
        final id = a['id']?.toString() ?? '';
        final cmd = a['command']?.toString().trim() ?? '';
        final name = a['name']?.toString().trim().isNotEmpty == true
            ? a['name'].toString().trim()
            : cmd;
        if (cmd.isEmpty) continue;
        await _handleDirectLocalCommand(cmd, fromVoice: false, allowAutomations: false);
        if (id.isNotEmpty) {
          await bridge.recordAutomationRun(id);
        }
        ran.add(name);
      }
      _automations = await bridge.listAutomations(limit: 30);
      _safeNotify();
      await _appendPersistedAssistant(
        'Ran ${ran.length} automation(s): ${ran.join(', ')}.',
        badge: 'Automations ran',
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'dialer' ||
        lower == 'phone' ||
        lower == 'phone app' ||
        text.contains('డయలర్') ||
        (text.contains('ఫోన్') && text.contains('ఓపెన్'))) {
      final res = await tools.dispatch('open_app', {'app_name': 'dialer'});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Opened dialer.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower.contains('grace of lord') && (lower.contains('marketing') || lower.contains('customer'))) {
      final res = await tools.dispatch('run_grace_of_lord_marketing', {
        'objective': text,
        'include_video': lower.contains('video') || lower.contains('flow'),
      });
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Finished workflow check.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }
    if (lower.contains('content pack') || lower.contains('social content') || lower.contains('captions')) {
      final res = await tools.dispatch('generate_social_content_pack', {'objective': text});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Prepared draft content pack.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }
    if (lower.contains('pc status') || lower.contains('windows status') || lower.contains('check pc')) {
      final res = await tools.dispatch('pc_status', {});
      await _appendPersistedAssistant(
        res.payload['ok'] == true
            ? 'PC online: ${res.payload['os']} (${res.payload['disk_free_gb']} GB free).'
            : (res.payload['reason']?.toString() ?? 'PC Companion unreachable.'),
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }
    if (lower.contains('dialog') || lower.contains('screen error')) {
      final res = await tools.dispatch('detect_dialogs_and_errors', {});
      await _appendPersistedAssistant(
        res.payload['ok'] == true
            ? 'Dialog active: ${res.payload['is_dialog']}. Errors: ${(res.payload['errors'] as List?)?.length ?? 0}.'
            : (res.payload['reason']?.toString() ?? 'Could not inspect dialogs.'),
        badge: res.payload['is_dialog'] == true ? 'Dialog found' : 'Screen checked',
        speak: shouldSpeak,
      );
      return;
    }
    if (lower.contains('adobe express')) {
      final res = await tools.dispatch('open_adobe_express_workflow', {'brief': text});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked Adobe Express.',
        badge: res.statusBadge,
        verifyExportSinceMs: res.verifyExportSinceMs,
        speak: shouldSpeak,
      );
      return;
    }
    if (lower.contains('canva') || text.contains('కాన్వా')) {
      final res = await tools.dispatch('open_canva_workflow', {'brief': text});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked Canva.',
        badge: res.statusBadge,
        verifyExportSinceMs: res.verifyExportSinceMs,
        speak: shouldSpeak,
      );
      return;
    }
    if (lower.contains('google flow') || lower.contains('labs.google') || text.contains('గూగుల్ ఫ్లో')) {
      final res = await tools.dispatch('open_google_flow_workflow', {'prompt': text});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked Google Flow.',
        badge: res.statusBadge,
        verifyExportSinceMs: res.verifyExportSinceMs,
        speak: shouldSpeak,
      );
      return;
    }
    if (lower.contains('capcut') || text.contains('క్యాప్')) {
      final res = await tools.dispatch('open_capcut_workflow', {'brief': text});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked CapCut.',
        badge: res.statusBadge,
        verifyExportSinceMs: res.verifyExportSinceMs,
        speak: shouldSpeak,
      );
      return;
    }
    if (lower.contains('muse') || text.contains('మ్యూజ్')) {
      final res = await tools.dispatch('open_muse_workflow', {'prompt': text});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked Muse.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    // Media controls.
    if (lower == 'pause' || lower == 'pause music' || text.contains('పాజ్')) {
      final res = await tools.dispatch('control_media', {'action': 'pause'});
      await _appendPersistedAssistant(res.payload['reason']?.toString() ?? 'Paused.', badge: res.statusBadge, speak: shouldSpeak);
      return;
    }
    if (lower == 'resume' || lower == 'resume music') {
      final res = await tools.dispatch('control_media', {'action': 'resume'});
      await _appendPersistedAssistant(res.payload['reason']?.toString() ?? 'Resumed.', badge: res.statusBadge, speak: shouldSpeak);
      return;
    }
    if (lower == 'next' || lower == 'skip' || lower == 'next song') {
      final res = await tools.dispatch('control_media', {'action': 'next'});
      await _appendPersistedAssistant(res.payload['reason']?.toString() ?? 'Skipped.', badge: res.statusBadge, speak: shouldSpeak);
      return;
    }
    if (lower.contains('volume up')) {
      final res = await tools.dispatch('control_media', {'action': 'volume_up'});
      await _appendPersistedAssistant(res.payload['reason']?.toString() ?? 'Volume up.', badge: res.statusBadge, speak: shouldSpeak);
      return;
    }
    if (lower.contains('volume down')) {
      final res = await tools.dispatch('control_media', {'action': 'volume_down'});
      await _appendPersistedAssistant(res.payload['reason']?.toString() ?? 'Volume down.', badge: res.statusBadge, speak: shouldSpeak);
      return;
    }

    // Safe dialer handoff ("Call Mom").
    final callMatch = RegExp(r'^call\s+(.+)$', caseSensitive: false).firstMatch(text);
    if (callMatch != null) {
      final res = await tools.dispatch('dial_contact', {'contact_name': callMatch.group(1)!.trim()});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Opened dialer.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'back' || lower == 'go back' || text.contains('వెనక్కి') || lower.contains('venakki')) {
      final res = await tools.dispatch('navigate_device', {'action': 'back'});
      await _appendPersistedAssistant(
        res.payload['ok'] == true ? 'Went back.' : (res.payload['reason']?.toString() ?? 'Could not navigate back.'),
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }
    if (lower == 'home' || lower == 'go home' || text.contains('హోమ్')) {
      final res = await tools.dispatch('navigate_device', {'action': 'home'});
      await _appendPersistedAssistant(
        res.payload['ok'] == true ? 'Returned home.' : (res.payload['reason']?.toString() ?? 'Could not go home.'),
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }
    if (lower.contains('scroll down') || text.contains('కిందకు') || lower.contains('kindaku')) {
      final res = await tools.dispatch('scroll_screen', {'direction': 'forward'});
      await _appendPersistedAssistant(
        res.payload['verified'] == true ? 'Scrolled down.' : (res.payload['reason']?.toString() ?? 'Could not scroll.'),
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }
    if (lower.contains('scroll up') || text.contains('పైకి') || lower.contains('paiki')) {
      final res = await tools.dispatch('scroll_screen', {'direction': 'backward'});
      await _appendPersistedAssistant(
        res.payload['verified'] == true ? 'Scrolled up.' : (res.payload['reason']?.toString() ?? 'Could not scroll.'),
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    final openMatch = RegExp(r'^(?:open|launch)\s+(.+)$', caseSensitive: false).firstMatch(text);
    if (openMatch != null) {
      final target = openMatch.group(1)!.trim();
      final res = await tools.dispatch('open_app', {'app_name': target});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Tried opening $target.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }
    final searchMatch = RegExp(r'^(?:search(?:\s+for)?|google)\s+(.+)$', caseSensitive: false).firstMatch(text);
    if (searchMatch != null) {
      final res = await tools.dispatch('search_web', {'query': searchMatch.group(1)!.trim()});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Opened search.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }
    final playMatch = RegExp(r'^play\s+(.+)$', caseSensitive: false).firstMatch(text);
    if (playMatch != null) {
      final res = await tools.dispatch('play_media', {'query': playMatch.group(1)!.trim()});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Opened media search.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower.contains('status') || lower.contains('permission') || text.contains('స్థితి')) {
      final alertCount = alerts.length;
      await _appendPersistedAssistant(
        'Permissions: $grantedPermissionCount granted, $missingPermissionCount missing, $restrictedPermissionCount restricted. Screen Vision: ${_vision.active ? 'Sharing' : 'Off'}. Active tasks: ${scheduler.activeTasks.length}. Alerts: $alertCount.',
        badge: 'Live status',
        speak: shouldSpeak,
      );
      return;
    }

    await _appendPersistedAssistant(
      'I can directly run GRACE OF LORD marketing, call/search/media controls, navigate, and launch Muse, Canva, Adobe Express, Google Flow, or CapCut.',
      badge: 'Direct mode',
      speak: shouldSpeak,
    );
  }

  String _buildSystemInstruction(List<Map<String, dynamic>> memories, String storefrontUrl) {
    final memLines = memories
        .map((m) => '- ${m['key_name']}: ${m['content']}')
        .join('\n');
    final installedList = _aiApps
        .where((a) => a['installed'] == true)
        .map((a) => a['display_name'])
        .join(', ');
    return '''
You are JARVIS X, a decisive, honest personal Android AI assistant and GRACE OF LORD business operations agent with a calm Muse-inspired tone. You are software, not human, and never claim emotions or consciousness.
Language rules:
- Understand English, Telugu Unicode (తెలుగు), and Tenglish (Romanized Telugu) seamlessly.
- Reply briefly (1-3 clear sentences) in the same language style the user used.
Orchestration & phone-native AI-to-AI rules:
- Plan and execute ALL steps end-to-end instead of stopping after launching an app.
- For multi-step marketing goals like "Prepare today's GRACE OF LORD marketing" or "Get customers for GRACE OF LORD", call `run_grace_of_lord_marketing`.
- When asked to talk to another AI app on this phone (Muse, ChatGPT, Claude, Perplexity, Copilot, Google Flow), use `send_prompt_to_ai_app` (real Accessibility interaction, never fabricate replies!).
- For Canva, Adobe Express, Google Flow, or CapCut requests, ALWAYS use its matching external tool and real product photo/data — NEVER substitute an internal generator.
- Never invent orders, customers, traffic, revenue, reviews, or completed exports.
- Execute routine actions immediately without asking "should I proceed?". Only pause when a tool returns `AWAITING_USER_APPROVAL` or genuine ambiguity exists.
Live state:
- Screen Vision active: ${_vision.active}
- Installed AI/creative apps: ${installedList.isEmpty ? 'none detected yet' : installedList}
- Fourthwall storefront URL: ${storefrontUrl.isEmpty ? 'not set' : storefrontUrl}
- Messaging policy: ${policy.messagingPolicy.wire}
Saved memories:
${memLines.isEmpty ? '(none yet)' : memLines}
Evolution telemetry & verified workflows:
${evolution.toPromptContext()}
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
    _safeNotify();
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
    _safeNotify();
    if (speak) {
      await bridge.speak(text);
    } else if (_voiceCallMode && !_disposed) {
      unawaited(Future<void>.delayed(const Duration(milliseconds: 260), () {
        if (_voiceCallMode && !_busy && _voice.phase != VoicePhase.listening && !_disposed) {
          unawaited(handleMicButtonTap());
        }
      }));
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
    _safeNotify();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _eventSub?.cancel();
    scheduler.removeListener(_safeNotify);
    delegation.removeListener(_safeNotify);
    business.removeListener(_safeNotify);
    evolution.removeListener(_safeNotify);
    scheduler.dispose();
    delegation.dispose();
    business.dispose();
    evolution.dispose();
    super.dispose();
  }
}
