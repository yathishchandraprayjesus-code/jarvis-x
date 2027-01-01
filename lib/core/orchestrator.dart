import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'adaptive_prompt_engine.dart';
import 'ai_supervisor.dart';
import 'authorization_policy.dart';
import 'business_workspace.dart';
import 'collaboration_engine.dart';
import 'delegation_engine.dart';
import 'evolution_engine.dart';
import 'models.dart';
import 'native_bridge.dart';
import 'proactive_monitor.dart';
import 'reminder_engine.dart';
import 'resource_scheduler.dart';
import '../ui/jarvis_theme.dart';
import 'tool_registry.dart';

/// Central Assistant Orchestrator (preserves AiHttpBridge.kt untouched).
///
/// Unifies natural English/Telugu/Tenglish conversation, continuous Voice Call
/// mode, phone-native AI-to-AI orchestration, ChatGPT <-> Antigravity
/// collaboration, GRACE OF LORD autonomous marketing delegation,
/// AdaptivePromptEngine customization & preference learning, AiSupervisor
/// multi-round critique/failover & 5m no-reply continuation, ReminderEngine
/// timed/missed-task recovery, EvolutionEngine self-diagnosis/learning,
/// proactive monitoring, and approvals.
class AssistantOrchestrator extends ChangeNotifier {
  AssistantOrchestrator({required this.bridge}) {
    scheduler = ResourceScheduler(bridge);
    policy = AuthorizationPolicy(bridge);
    delegation = DelegationEngine(bridge);
    business = BusinessWorkspace(bridge);
    evolution = EvolutionEngine(bridge);
    promptEngine = AdaptivePromptEngine(bridge);
    collaboration = CollaborationEngine(bridge);
    reminders = ReminderEngine(bridge);
    supervisor = AiSupervisor(
      bridge: bridge,
      promptEngine: promptEngine,
      evolution: evolution,
    );
    supervisor.onAutoContinued = (dec) {
      unawaited(
        _appendPersistedAssistant(
          'Auto-continued after 5m no reply (${dec.category}): ${dec.assumptionNote} → ${dec.resolution}',
          badge: 'Auto-continued',
        ),
      );
    };
    reminders.onExecuteReminder = (item) async {
      if (_aiConfig.configured && !_busy) {
        await submitUserMessage(item.command, fromVoice: false);
      } else {
        await _handleDirectLocalCommand(item.command, fromVoice: false);
      }
      return _messages.isNotEmpty ? _messages.last.content : 'Executed "${item.command}".';
    };
    reminders.onReminderReport = (item, message) {
      unawaited(
        _appendPersistedAssistant(
          message,
          badge: item.status == 'DEFERRED_LOCKED'
              ? 'Phone locked'
              : (item.status == 'MISSED_RECOVERED' ? 'Missed recovered' : 'Reminder'),
        ),
      );
    };
    tools = JarvisToolRegistry(
      bridge: bridge,
      scheduler: scheduler,
      policy: policy,
      delegation: delegation,
      business: business,
      evolution: evolution,
      promptEngine: promptEngine,
      supervisor: supervisor,
      collaboration: collaboration,
      reminders: reminders,
    );
    scheduler.addListener(_safeNotify);
    delegation.addListener(_safeNotify);
    business.addListener(_safeNotify);
    evolution.addListener(_safeNotify);
    promptEngine.addListener(_safeNotify);
    supervisor.addListener(_safeNotify);
    collaboration.addListener(_safeNotify);
    reminders.addListener(_safeNotify);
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
  late final AdaptivePromptEngine promptEngine;
  late final AiSupervisor supervisor;
  late final CollaborationEngine collaboration;
  late final ReminderEngine reminders;
  late final JarvisToolRegistry tools;

  StreamSubscription<Map<String, dynamic>>? _eventSub;
  String _conversationId = 'conv_main';
  final List<ChatMessage> _messages = [];
  final Set<String> _resolvedApprovalIds = {};
  List<PermissionItem> _permissions = [];
  List<Map<String, dynamic>> _aiApps = [];
  List<Map<String, dynamic>> _automations = [];
  List<Map<String, dynamic>> _mediaAssets = [];
  List<Map<String, dynamic>> _memories = [];
  JarvisThemePreset _themePreset = JarvisThemePreset.midnightTeal;
  VoiceStatus _voice = const VoiceStatus();
  ScreenVisionStatus _vision = const ScreenVisionStatus();
  AiConfigStatus _aiConfig = const AiConfigStatus();
  String _lastForegroundPackage = '';
  bool _busy = false;
  bool _speakReplies = true;
  bool _voiceCallMode = false;
  bool _disposed = false;

  List<ChatMessage> get messages => List.unmodifiable(_messages);
  List<PermissionItem> get permissions => List.unmodifiable(_permissions);
  List<Map<String, dynamic>> get aiApps => List.unmodifiable(_aiApps);
  List<Map<String, dynamic>> get automations => List.unmodifiable(_automations);
  List<Map<String, dynamic>> get mediaAssets => List.unmodifiable(_mediaAssets);
  List<Map<String, dynamic>> get memories => List.unmodifiable(_memories);
  JarvisThemePreset get themePreset => _themePreset;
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
        workflows: delegation.workflows
            .map((w) => {
                  'id': w.id,
                  'title': w.title,
                  'stage': w.stage.name,
                  'quality_score': w.qualityScore,
                  'error_detail': w.errorDetail,
                })
            .toList(),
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
              'Hi, I\'m JARVIS X. Tell me what you\'d like done in English or Telugu — I can handle the campaign, check everything, ask ChatGPT, stage work for Antigravity, set reminders, or message Mom safely.',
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
      bridge.getSetting('ui_theme_preset'),
      bridge.listWorkspaceAssets(),
      bridge.searchMemories('', limit: 40),
      policy.load(),
      scheduler.loadPersisted(),
      delegation.loadPersisted(),
      business.load(),
      evolution.load(),
      promptEngine.load(),
      supervisor.load(),
      collaboration.load(),
      reminders.load(),
    ]);
    _permissions = results[0] as List<PermissionItem>;
    _voice = results[1] as VoiceStatus;
    _vision = results[2] as ScreenVisionStatus;
    _aiConfig = results[3] as AiConfigStatus;
    _speakReplies = (results[4] as String?) != '0';
    _resolvedApprovalIds.addAll(results[5] as List<String>);
    _aiApps = results[6] as List<Map<String, dynamic>>;
    _automations = results[7] as List<Map<String, dynamic>>;
    _themePreset = JarvisThemePreset.fromWire(results[8] as String?);
    _mediaAssets = results[9] as List<Map<String, dynamic>>;
    _memories = results[10] as List<Map<String, dynamic>>;
    await supervisor.resolveOverdueDecisions();
    await reminders.processDueReminders();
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
      case 'foreground_app_changed':
        final pkg = event['active_package']?.toString() ?? '';
        if (pkg.isNotEmpty) {
          _lastForegroundPackage = pkg;
        }
    }
  }

  Future<void> refreshStatus() async {
    _permissions = await bridge.getPermissionsSnapshot();
    _voice = await bridge.getVoiceStatus();
    _vision = await bridge.getScreenVisionStatus();
    _aiConfig = await bridge.getAiConfig();
    _aiApps = await bridge.discoverAiApps();
    _automations = await bridge.listAutomations(limit: 30);
    _mediaAssets = await bridge.listWorkspaceAssets();
    _memories = await bridge.searchMemories('', limit: 40);
    await policy.load();
    await business.load();
    await supervisor.resolveOverdueDecisions();
    await reminders.processDueReminders();
    _safeNotify();
  }

  Future<void> setThemePreset(JarvisThemePreset preset) async {
    _themePreset = preset;
    await bridge.putSetting('ui_theme_preset', preset.name);
    _safeNotify();
  }

  Future<Map<String, dynamic>> pickAndAddMedia() async {
    final res = await bridge.pickWorkspaceMedia();
    _mediaAssets = await bridge.listWorkspaceAssets();
    _safeNotify();
    return res;
  }

  Future<bool> deleteMediaAsset(String filename) async {
    final ok = await bridge.deleteWorkspaceAsset(filename);
    _mediaAssets = await bridge.listWorkspaceAssets();
    _safeNotify();
    return ok;
  }

  Future<String> saveUserMemory(String keyName, String content) async {
    final k = keyName.trim();
    final v = content.trim();
    if (k.isEmpty || v.isEmpty) return '';
    final id = await bridge.saveMemory(k, v);
    _memories = await bridge.searchMemories('', limit: 40);
    _safeNotify();
    return id;
  }

  Future<bool> deleteUserMemory(String id) async {
    if (id.trim().isEmpty) return false;
    final ok = await bridge.deleteMemory(id);
    _memories = await bridge.searchMemories('', limit: 40);
    _safeNotify();
    return ok;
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
          micItem.isPermanentlyDenied
              ? 'Microphone permission is blocked in Android Settings. Open ${micItem.settingsHint.isEmpty ? 'App Info -> Permissions -> Microphone' : micItem.settingsHint}.'
              : 'Microphone permission was declined earlier. Open Settings & Permissions and tap Microphone (or ${micItem.settingsHint.isEmpty ? 'App Info -> Permissions -> Microphone' : micItem.settingsHint}) to grant it once.',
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
              : 'Microphone permission wasn\'t granted. Tap Mic again or enable it in Settings whenever ready.',
          badge: 'Mic needed',
        );
        return;
      }
    }

    // Do NOT show fake green listening / audioLevel before Android fires onReadyForSpeech().
    _voice = _voice.copyWith(phase: VoicePhase.thinking, detail: 'Starting microphone...', partialText: '', audioLevel: 0.0);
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
          _voice = _voice.copyWith(phase: VoicePhase.idle, detail: '');
          _appendLocalAssistant('Voice call ended.', badge: 'Ended');
          return;
        }
        if (_busy) {
          _appendLocalAssistant(
            'Heard "$transcript" while finishing the previous step. Send it again in a second.',
            badge: 'Busy',
          );
          _voice = _voice.copyWith(phase: VoicePhase.idle, detail: '');
          _safeNotify();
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
    _voice = _voice.copyWith(phase: VoicePhase.idle, detail: '');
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

    await supervisor.resolvePendingByUser(text);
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

    // --- Collaboration, Family & Conversational Short Commands ---
    final parsedRem = ReminderEngine.parseReminderPhrase(text);
    if (parsedRem != null) {
      final dueUtc = DateTime.now().toUtc().add(parsedRem.delay);
      final item = await reminders.scheduleReminder(
        title: parsedRem.command,
        command: parsedRem.command,
        dueAtUtc: dueUtc,
      );
      await _appendPersistedAssistant(
        'Saved reminder "${item.title}" for ${parsedRem.delay.inMinutes >= 1 ? '${parsedRem.delay.inMinutes}m' : '${parsedRem.delay.inSeconds}s'} from now.'
        '${item.requiresUnlockedScreen ? ' Note: needs unlocked screen to launch apps.' : ''}',
        badge: 'Reminder set',
        speak: shouldSpeak,
      );
      return;
    }
    if (lower == 'list reminders' || lower == 'show reminders' || lower == 'my reminders' || lower == 'reminders') {
      final res = await tools.dispatch('list_reminders', {});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked reminders.',
        badge: 'Reminders',
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'handle the campaign' || lower == 'handle campaign' || lower == 'run the campaign') {
      final res = await tools.dispatch('run_grace_of_lord_marketing', {
        'objective': 'Handle the complete zero-budget GRACE OF LORD USA/UK campaign (audit, prompt refinement, Muse supervision, designs, video brief, and order check)',
        'include_video': true,
      });
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Campaign workflow started.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'fix it' || lower == 'fix this') {
      final diag = await tools.dispatch('run_self_diagnosis', {});
      final failedTask = scheduler.tasks.where((t) => t.status == TaskStatus.failed && scheduler.canRetryTask(t)).firstOrNull;
      if (failedTask != null) {
        await scheduler.resumeTask(failedTask.id);
        await _appendPersistedAssistant(
          'I\'m on it — retried "${failedTask.title}" and ran self-diagnosis (${(diag.payload['proposals'] as List?)?.length ?? 0} proposal(s)).',
          badge: 'Retried task',
          speak: shouldSpeak,
        );
        return;
      }
      final latestWf = delegation.workflows.firstOrNull;
      if (latestWf != null && latestWf.stage != DelegationStage.completed) {
        final cont = await tools.dispatch('continue_latest_workflow', {});
        await _appendPersistedAssistant(
          cont.payload['reason']?.toString() ?? 'Checked latest workflow.',
          badge: cont.statusBadge,
          speak: shouldSpeak,
        );
        return;
      }
      await _appendPersistedAssistant(
        'Nothing looks stuck right now — self-diagnosis found ${(diag.payload['proposals'] as List?)?.length ?? 0} proposal(s).',
        badge: 'Diagnosis done',
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'make it professional' || lower.startsWith('make it more professional')) {
      final res = await tools.dispatch('improve_latest_workflow', {
        'feedback': 'Make tone, structure, typography, and creative quality more professional, refined, and cohesive.',
      });
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Refined latest workflow to be more professional.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'ask chatgpt' || lower.startsWith('ask chatgpt ')) {
      final customQ = text.replaceFirst(RegExp(r'^ask chatgpt[: ]*', caseSensitive: false), '').trim();
      final objective = customQ.isNotEmpty
          ? customQ
          : (delegation.workflows.firstOrNull?.objective.isNotEmpty == true
              ? delegation.workflows.first.objective
              : 'Review my active GRACE OF LORD campaign and suggest the single highest-impact improvement.');
      final res = await tools.dispatch('ask_chatgpt_review', {'prompt': objective});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked ChatGPT.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'give it to antigravity' || lower == 'send to antigravity') {
      final latestCollab = collaboration.latestSession;
      final promptToStage = latestCollab?.latestApprovedPrompt.isNotEmpty == true
          ? latestCollab!.latestApprovedPrompt
          : (delegation.workflows.firstOrNull?.objective.isNotEmpty == true
              ? delegation.workflows.first.objective
              : text);
      final res = await tools.dispatch('stage_antigravity_task', {
        'prompt': promptToStage,
        'objective': latestCollab?.objective ?? 'Execute latest approved task in Antigravity',
      });
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Prepared Antigravity PC handoff.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'check everything' || lower == 'full check') {
      final briefing = await _buildLiveBriefing();
      final diag = await tools.dispatch('run_self_diagnosis', {});
      final sup = await tools.dispatch('get_supervisor_report', {});
      final props = (diag.payload['proposals'] as List?)?.length ?? 0;
      final pc = await bridge.pcCommand(action: 'system_status');
      final pcNote = pc['ok'] == true ? 'PC online' : 'PC offline/unconfigured';
      await _appendPersistedAssistant(
        '$briefing Permissions: $grantedPermissionCount granted, $missingPermissionCount missing, $restrictedPermissionCount restricted. $pcNote. $props diagnostic proposal(s). ${sup.payload['reason']}',
        badge: 'Full check',
        speak: shouldSpeak,
      );
      return;
    }

    final tellFamilyMatch = RegExp(
      r'^(?:tell|message|msg|text)\s+(mom|mother|amma|dad|father|nanna|appa|brother|anna|sister|akka)(?:\s+(?:that\s+)?(.+))?$',
      caseSensitive: false,
    ).firstMatch(text);
    final teluguMomMatch = RegExp(r'^అమ్మకు(?:\s+చెప్పు|\s+మెసేజ్)?\s*(.*)$').firstMatch(text);
    if (tellFamilyMatch != null || teluguMomMatch != null) {
      final targetName = tellFamilyMatch != null ? tellFamilyMatch.group(1)!.trim() : 'అమ్మ';
      final body = (tellFamilyMatch != null ? tellFamilyMatch.group(2) : teluguMomMatch?.group(1))?.trim() ?? '';
      if (body.isEmpty) {
        await _appendPersistedAssistant(
          'Sure — what would you like me to tell $targetName?',
          badge: 'Message needed',
          speak: shouldSpeak,
        );
        return;
      }
      final res = await tools.dispatch('send_whatsapp_message', {
        'contact_name': targetName,
        'message': body,
      });
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Prepared WhatsApp message for $targetName.',
        badge: res.statusBadge,
        approval: res.approval,
        speak: shouldSpeak,
      );
      return;
    }

    // --- Autonomous Operator Short Commands ---
    if (lower.startsWith('start a campaign') ||
        lower.startsWith('start campaign') ||
        lower.startsWith('launch campaign') ||
        lower.contains('do everything') ||
        lower.contains('campaign about our') ||
        lower.contains('campaign for our')) {
      final res = await tools.dispatch('run_grace_of_lord_marketing', {
        'objective': lower.contains('do everything')
            ? 'Full zero-budget GRACE OF LORD USA/UK campaign (audit, prompt refinement, Muse research, designs, video brief, and conversion check)'
            : text,
        'include_video': true,
      });
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Started autonomous campaign workflow.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'yes' ||
        lower == 'do it' ||
        lower == 'go ahead' ||
        lower == 'ok do it' ||
        lower == 'approve' ||
        lower == 'confirmed') {
      final pendingApprovalMsg = _messages
          .reversed
          .where((m) => m.approval != null && m.approvalDecision == null)
          .firstOrNull;
      if (pendingApprovalMsg != null) {
        await resolveApproval(pendingApprovalMsg.approval!, approved: true);
        return;
      }
      final pausedTask = scheduler.tasks
          .where((t) => t.status == TaskStatus.paused && scheduler.canRetryTask(t))
          .firstOrNull;
      if (pausedTask != null) {
        await scheduler.resumeTask(pausedTask.id);
        await _appendPersistedAssistant(
          'Resumed "${pausedTask.title}".',
          badge: 'Resumed',
          speak: shouldSpeak,
        );
        return;
      }
      final res = await tools.dispatch('continue_latest_workflow', {});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'No pending approval or paused task found right now.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'no' || lower == 'cancel that' || lower == 'reject') {
      final pendingApprovalMsg = _messages
          .reversed
          .where((m) => m.approval != null && m.approvalDecision == null)
          .firstOrNull;
      if (pendingApprovalMsg != null) {
        await resolveApproval(pendingApprovalMsg.approval!, approved: false);
        return;
      }
      await _appendPersistedAssistant(
        'Nothing pending to cancel.',
        badge: 'Idle',
        speak: shouldSpeak,
      );
      return;
    }

    final hasPausedOrIncomplete = scheduler.tasks.any((t) => t.status == TaskStatus.paused && scheduler.canRetryTask(t)) ||
        delegation.workflows.any((w) => w.stage != DelegationStage.completed);
    if (lower == 'continue' ||
        lower == 'continue workflow' ||
        (lower == 'resume' && hasPausedOrIncomplete) ||
        text.contains('కొనసాగించు')) {
      final resumedIds = <String>[];
      for (final t in scheduler.tasks.where((t) => t.status == TaskStatus.paused && scheduler.canRetryTask(t)).toList()) {
        final ok = await scheduler.resumeTask(t.id);
        if (ok) resumedIds.add(t.title);
      }
      final res = await tools.dispatch('continue_latest_workflow', {});
      final msg = resumedIds.isNotEmpty
          ? 'Resumed ${resumedIds.length} paused task(s). ${res.payload['reason']}'
          : (res.payload['reason']?.toString() ?? 'Checked active workflows.');
      await _appendPersistedAssistant(msg, badge: res.statusBadge, speak: shouldSpeak);
      return;
    }

    if (lower.startsWith('make it better') ||
        lower.startsWith('make this better') ||
        lower.startsWith('improve it') ||
        lower.startsWith('improve this') ||
        lower.startsWith('improve campaign')) {
      final critique = text
          .replaceFirst(
            RegExp(r'^(?:make it better|make this better|improve it|improve this|improve campaign)[,: ]*', caseSensitive: false),
            '',
          )
          .trim();
      final res = await tools.dispatch('improve_latest_workflow', {
        if (critique.isNotEmpty) 'feedback': critique,
      });
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Improved latest campaign.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'use muse' || lower == 'ask muse') {
      final latestWf = delegation.workflows.firstOrNull;
      final promptGoal = latestWf?.objective.isNotEmpty == true
          ? latestWf!.objective
          : 'Research organic zero-budget USA and UK buyer interests for GRACE OF LORD';
      final res = await tools.dispatch('send_prompt_to_ai_app', {
        'app_key': 'muse',
        'prompt': promptGoal,
        'task_type': 'research',
      });
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Attempted Muse interaction.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'create pictures' ||
        lower == 'create images' ||
        lower == 'make pictures' ||
        lower == 'make posters' ||
        lower == 'design poster') {
      final latestProd = await bridge.getLatestProduct();
      final spec = promptEngine.customizePrompt(
        rawInstruction: text,
        taskType: 'image_design',
        targetTool: promptEngine.preferredDesignTool,
        productSummary: latestProd['ok'] == true
            ? '${latestProd['title']} (${latestProd['price'] ?? ''} ${latestProd['currency'] ?? ''})'.trim()
            : null,
        hasRealProductPhoto: latestProd['local_image_filename']?.toString().isNotEmpty == true,
        storefrontUrl: business.storefrontUrl,
      );
      final toolName = promptEngine.preferredDesignTool == 'adobe_express'
          ? 'open_adobe_express_workflow'
          : 'open_canva_workflow';
      final res = await tools.dispatch(toolName, {'brief': spec.customizedPrompt});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Prepared design workflow.',
        badge: res.statusBadge,
        verifyExportSinceMs: res.verifyExportSinceMs,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'create videos' ||
        lower == 'create video' ||
        lower == 'make video' ||
        lower == 'make videos') {
      final latestProd = await bridge.getLatestProduct();
      final spec = promptEngine.customizePrompt(
        rawInstruction: text,
        taskType: 'video_generation',
        targetTool: 'google_flow',
        productSummary: latestProd['ok'] == true
            ? '${latestProd['title']} (${latestProd['price'] ?? ''} ${latestProd['currency'] ?? ''})'.trim()
            : null,
        hasRealProductPhoto: latestProd['local_image_filename']?.toString().isNotEmpty == true,
        storefrontUrl: business.storefrontUrl,
      );
      final res = await tools.dispatch('open_google_flow_workflow', {'prompt': spec.customizedPrompt});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Prepared video workflow in Google Flow.',
        badge: res.statusBadge,
        verifyExportSinceMs: res.verifyExportSinceMs,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower.contains('check orders') || lower == 'orders' || lower.contains('check sales') || lower.contains('check visitors')) {
      final res = await tools.dispatch('check_fourthwall_orders', {});
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked Fourthwall dashboard and storefront.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower.contains('find customers') || lower.contains('get customers') || lower.contains('more customers')) {
      final audit = await business.runAudit();
      final gaps = business.diagnoseZeroOrders(audit);
      final res = await tools.dispatch('run_grace_of_lord_marketing', {
        'objective': 'Find genuine organic zero-budget USA and UK customers for GRACE OF LORD. Fix gaps: ${gaps.take(2).join('; ')}',
        'include_video': false,
      });
      await _appendPersistedAssistant(
        '${res.payload['reason']} Store conversion findings: ${gaps.take(2).join(' | ')}',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower.contains('fix the jarvis x project') ||
        lower.contains('fix jarvis x') ||
        lower.contains('debug jarvis x') ||
        lower.contains('repair jarvis x')) {
      final diagInfo = await _buildJarvisDevDiagnosticPacket();
      final packet = diagInfo.packet;
      await bridge.saveMemory('jarvis_dev_diagnostics', packet, memoryType: 'diagnostics');
      _memories = await bridge.searchMemories('', limit: 40);
      if (diagInfo.pcOnline) {
        final collab = await tools.dispatch('run_chatgpt_antigravity_collab', {
          'objective': 'Analyze live JARVIS X diagnostics and propose verified fixes preserving AiHttpBridge.kt and signing credentials.',
          'project_context': packet,
          'errors_or_logs': diagInfo.errorsSummary,
          'max_cycles': 1,
        });
        await _appendPersistedAssistant(
          'Collected live diagnostics and started ChatGPT <-> Antigravity staging. ${collab.payload['reason'] ?? ''}\n\n$packet',
          badge: collab.statusBadge,
          speak: shouldSpeak,
        );
        return;
      }
      final chatgptInstalled = _aiApps.any((a) => a['key'] == 'chatgpt' && a['installed'] == true);
      if (chatgptInstalled) {
        final res = await tools.dispatch('ask_chatgpt_review', {'prompt': packet});
        await _appendPersistedAssistant(
          'Collected live diagnostics and sent to ChatGPT (${res.payload['status'] ?? 'checked'}). ${res.payload['reason'] ?? ''}\n\n$packet',
          badge: res.statusBadge,
          speak: shouldSpeak,
        );
        return;
      }
      await _appendPersistedAssistant(
        'Saved live JARVIS X diagnostic packet (no paired PC Companion or native ChatGPT app detected — no external reply fabricated).\n\n$packet',
        badge: 'Diagnostics ready',
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'prepare muse review' ||
        lower == 'share review with muse' ||
        lower == 'muse review' ||
        lower == 'ask muse to review') {
      final diagInfo = await _buildJarvisDevDiagnosticPacket();
      final reviewPrompt = 'Please perform an honest engineering review of this live JARVIS X status snapshot. '
          'Identify reliability, UX, multitasking, and verification gaps without inventing device test results:\n${diagInfo.packet}';
      final res = await tools.dispatch('open_muse_workflow', {'prompt': reviewPrompt});
      await _appendPersistedAssistant(
        'Prepared factual Muse review packet (${res.payload['status'] ?? 'staged'}). No Muse response was fabricated.\n${res.payload['reason'] ?? ''}',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    final batchVideoMatch = RegExp(
      r'\b(?:create|make|generate|plan)\s+(one|two|three|four|five|[1-5])\s+(?:[a-z]+\s+){0,3}videos?\b',
      caseSensitive: false,
    ).firstMatch(text);
    final multiVideoEditMatch = lower.contains('videos') &&
        (lower.contains('capcut') || lower.contains('caption') || lower.contains('publish') || lower.contains('edit them'));
    if (batchVideoMatch != null || multiVideoEditMatch) {
      final count = _parseVideoCount(batchVideoMatch?.group(1) ?? lower);
      final platform = _detectSocialPlatform(lower);
      final res = await tools.dispatch('plan_batch_video_campaign', {
        'objective': text,
        'video_count': count,
        'platform': platform,
      });
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Planned $count-video campaign for $platform.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    final socialPostMatch = RegExp(
      r'^(?:post|publish|share)\s+(?:to|on)\s+(instagram|youtube|facebook|tiktok|pinterest|x|twitter|linkedin)(?:\s+(.+))?$',
      caseSensitive: false,
    ).firstMatch(text);
    if (socialPostMatch != null) {
      final rawPlat = socialPostMatch.group(1)!.toLowerCase();
      final platform = rawPlat == 'twitter' ? 'x' : rawPlat;
      final extraCaption = (socialPostMatch.group(2) ?? '').trim();
      final caption = extraCaption.isNotEmpty
          ? extraCaption
          : (delegation.workflows.firstOrNull?.contentPack.isNotEmpty == true
              ? delegation.workflows.first.contentPack
              : 'GRACE OF LORD — premium Christian streetwear. ${business.storefrontUrl}');
      final latestAsset = _mediaAssets.isNotEmpty ? _mediaAssets.first['name']?.toString() : null;
      final res = await tools.dispatch('open_social_post_workflow', {
        'platform': platform,
        'caption': caption,
        if (latestAsset != null && latestAsset.isNotEmpty) 'media_filename': latestAsset,
      });
      await _appendPersistedAssistant(
        '${res.payload['reason'] ?? 'Prepared social post draft.'} (Not marked published until you confirm in $platform.)',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'my media' || lower == 'media library' || lower == 'list media') {
      final res = await tools.dispatch('list_media_assets', {});
      _mediaAssets = await bridge.listWorkspaceAssets();
      _safeNotify();
      await _appendPersistedAssistant(
        res.payload['reason']?.toString() ?? 'Checked media library.',
        badge: res.statusBadge,
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'fix everything' || lower.startsWith('fix all')) {
      final diag = await tools.dispatch('run_self_diagnosis', {});
      final retried = <String>[];
      for (final t in scheduler.tasks.where((t) => t.status == TaskStatus.failed && scheduler.canRetryTask(t)).toList()) {
        if (await scheduler.resumeTask(t.id)) retried.add(t.title);
      }
      final permIssues = permissions.where((p) => p.isRebindNeeded || p.isPermanentlyDenied).map((p) => p.title).toList();
      final propCount = (diag.payload['proposals'] as List?)?.length ?? 0;
      await _appendPersistedAssistant(
        'Self-diagnosis found $propCount proposal(s). Retried ${retried.length} recoverable task(s).'
        '${permIssues.isNotEmpty ? ' Needs manual Android Settings action: ${permIssues.join(', ')}.' : ''}',
        badge: 'Diagnosis done',
        speak: shouldSpeak,
      );
      return;
    }

    if (lower == 'call me' || lower == 'call me with report') {
      final briefing = await _buildLiveBriefing();
      final phone = promptEngine.reportPhoneNumber.trim();
      if (phone.isEmpty) {
        await _appendPersistedAssistant(
          'No report phone number configured yet — add yours in Settings -> Operator & Preferences. Live briefing: $briefing',
          badge: 'Phone unset',
          speak: shouldSpeak || promptEngine.proactiveVoiceReports,
        );
        return;
      }
      final res = await tools.dispatch('dial_contact', {
        'phone_number': phone,
        'contact_name': 'Report Call',
      });
      await _appendPersistedAssistant(
        '${res.payload['reason']} Briefing: $briefing',
        badge: res.statusBadge,
        speak: shouldSpeak || promptEngine.proactiveVoiceReports,
      );
      return;
    }

    if (lower.contains('what\'s happening') ||
        lower.contains('whats happening') ||
        lower.contains('what is happening') ||
        text.contains('ఏం జరుగుతోంది')) {
      final briefing = await _buildLiveBriefing();
      await _appendPersistedAssistant(
        briefing,
        badge: 'Live briefing',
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

  Future<String> _buildLiveBriefing() async {
    final locked = await bridge.isDeviceLocked();
    String foreground = locked ? 'screen locked' : 'unknown (Accessibility off)';
    final a11yReady = _permissions.any((p) => p.key == 'accessibility' && p.isReady);
    if (!locked && a11yReady) {
      final scr = await bridge.inspectScreen();
      if (scr['ok'] == true && (scr['active_package']?.toString().isNotEmpty == true)) {
        foreground = scr['active_package'].toString();
        _lastForegroundPackage = foreground;
      } else if (_lastForegroundPackage.isNotEmpty) {
        foreground = _lastForegroundPackage;
      }
    }
    final latestWf = delegation.workflows.firstOrNull;
    final wfLine = latestWf == null
        ? 'No campaign run yet.'
        : 'Latest workflow: ${latestWf.title} (${latestWf.stage.label}'
            '${latestWf.qualityScore > 0 ? ', quality ${latestWf.qualityScore}/100' : ''}).';
    final alertList = alerts;
    final alertLine = alertList.isEmpty
        ? 'No health alerts.'
        : 'Top alert: ${alertList.first.title} — ${alertList.first.suggestedFix}';
    return 'Lock: ${locked ? 'Locked' : 'Unlocked'}. Foreground app: $foreground. '
        'Screen Vision: ${_vision.active ? 'Active' : 'Off'}. '
        'Active tasks: ${scheduler.activeTasks.length}. Reminders pending: ${reminders.pendingItems.length}. '
        '$wfLine $alertLine';
  }

  Future<({String packet, String errorsSummary, bool pcOnline})> _buildJarvisDevDiagnosticPacket() async {
    final briefing = await _buildLiveBriefing();
    final diag = await tools.dispatch('run_self_diagnosis', {});
    final proposals = (diag.payload['proposals'] as List?)?.whereType<Map>().toList() ?? [];
    final failedTasks = scheduler.tasks.where((t) => t.status == TaskStatus.failed).toList();
    final installedAi = _aiApps
        .where((a) => a['installed'] == true)
        .map((a) => a['display_name']?.toString() ?? a['key']?.toString() ?? '?')
        .toList();
    final pcCfg = await bridge.getPcConfig();
    final pcUrl = pcCfg['url']?.toString().trim() ?? '';
    bool pcOnline = false;
    String pcLine = 'unconfigured';
    if (pcUrl.isNotEmpty) {
      final pcRes = await bridge.pcCommand(action: 'system_status');
      pcOnline = pcRes['ok'] == true;
      pcLine = pcOnline ? 'online (${pcRes['os'] ?? 'Windows'})' : 'unreachable (${pcRes['reason'] ?? 'offline'})';
    }
    final errorsSummary = failedTasks.isEmpty
        ? (proposals.isEmpty ? 'No failed tasks recorded.' : proposals.take(3).map((p) => p['title']?.toString() ?? '').join('; '))
        : failedTasks.take(5).map((t) => '${t.title}: ${t.errorMessage}').join('; ');
    final packet = [
      'JARVIS X Live Diagnostics (factual snapshot — no fabricated Antigravity chat):',
      '- $briefing',
      '- Permissions: $grantedPermissionCount granted, $missingPermissionCount missing, $restrictedPermissionCount restricted.',
      '- Voice: recognizerAvailable=${_voice.recognizerAvailable}, package=${_voice.recognizerPackage.isEmpty ? 'default' : _voice.recognizerPackage}, locale=${_voice.locale}, ttsTelugu=${_voice.ttsTeluguStatus}.',
      '- Installed AI/creative apps: ${installedAi.isEmpty ? 'none detected' : installedAi.join(', ')}.',
      '- Media workspace assets: ${_mediaAssets.length}.',
      '- Windows PC Companion: $pcLine. (Antigravity IDE conversation history is only readable when staged via the paired PC Companion.)',
      '- Self-diagnosis proposals: ${proposals.length}.',
      '- Failed tasks: ${failedTasks.length} ($errorsSummary).',
    ].join('\n');
    return (packet: packet, errorsSummary: errorsSummary, pcOnline: pcOnline);
  }

  static int _parseVideoCount(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('five') || RegExp(r'\b5\b').hasMatch(lower)) return 5;
    if (lower.contains('four') || RegExp(r'\b4\b').hasMatch(lower)) return 4;
    if (lower.contains('three') || RegExp(r'\b3\b').hasMatch(lower)) return 3;
    if (lower.contains('two') || RegExp(r'\b2\b').hasMatch(lower)) return 2;
    if (lower.contains('one') || RegExp(r'\b1\b').hasMatch(lower)) return 1;
    return 3;
  }

  static String _detectSocialPlatform(String lower) {
    if (lower.contains('youtube') || lower.contains('shorts')) return 'youtube';
    if (lower.contains('tiktok')) return 'tiktok';
    if (lower.contains('facebook')) return 'facebook';
    if (lower.contains('pinterest')) return 'pinterest';
    if (lower.contains('linkedin')) return 'linkedin';
    if (lower.contains('twitter') || RegExp(r'\bx\b').hasMatch(lower)) return 'x';
    return 'instagram';
  }

  Future<void> checkOrdersNow() => submitUserMessage('Check orders');
  Future<void> findCustomersNow() => submitUserMessage('Find customers');
  Future<void> continueActiveWork() => submitUserMessage('Continue');
  Future<void> improveLatestCampaign([String? critique]) => submitUserMessage(
        critique != null && critique.trim().isNotEmpty
            ? 'Make it better: ${critique.trim()}'
            : 'Make it better',
      );

  String _buildSystemInstruction(List<Map<String, dynamic>> memories, String storefrontUrl) {
    final memLines = memories
        .map((m) => '- ${m['key_name']}: ${m['content']}')
        .join('\n');
    final installedList = _aiApps
        .where((a) => a['installed'] == true)
        .map((a) => a['display_name'])
        .join(', ');
    final effectiveStore = storefrontUrl.trim().isNotEmpty
        ? storefrontUrl.trim()
        : BusinessWorkspace.defaultStorefrontUrl;
    return '''
You are JARVIS X, an autonomous Android/PC controller and GRACE OF LORD business operations assistant. You are helpful software — never pretend to be human or claim real human feelings.
Personality & tone:
- Warm, calm, respectful, patient, and encouraging in English, Telugu Unicode (తెలుగు), or Tenglish — matching the user's style.
- Simplify explanations whenever the user sounds confused; celebrate real completed milestones warmly without exaggeration; communicate blockers calmly with the clearest next step.
Autonomous operator & collaboration rules:
- Understand short commands in full context: "Fix it", "Continue", "Make it professional", "Ask ChatGPT", "Give it to Antigravity", "Check everything", "Use Muse", "Tell Mom ...", "Handle the campaign", "Check orders", "Call me".
- For ChatGPT <-> Antigravity development collaboration, use `run_chatgpt_antigravity_collab` (honest file staging on paired Windows PC Companion — never invent replies from either app).
- For family contacts (Mom/Mother/Amma/అమ్మ, Dad/Father/Nanna/నాన్న), rely strictly on real Android contact resolution and destination verification — never invent numbers.
- NEVER forward raw short commands unchanged to external AI/creative apps — customize prompts for the target tool, real product details, USA/UK audience, and STRICT ZERO BUDGET.
- For "Check orders", call `check_fourthwall_orders` (never invent orders, visitors, sales, or revenue).
- Never access bank accounts, spend money, run paid ads/credits, change security settings, or send deceptive/bulk messages.
- Execute routine actions immediately; pause only for real approvals, sign-in walls, or missing OS permissions.
Live state:
- Screen Vision active: ${_vision.active}
- Installed AI/creative apps: ${installedList.isEmpty ? 'none detected yet' : installedList}
- Fourthwall storefront URL: $effectiveStore (USA/UK, ZERO budget)
- Messaging policy: ${policy.messagingPolicy.wire}
Learned user preferences & adaptive prompt profile:
${promptEngine.toPromptContext()}
Saved memories:
${memLines.isEmpty ? '(none yet)' : memLines}
Evolution telemetry & verified workflows:
${evolution.toPromptContext()}
Supervisor history & auto-continued assumptions:
${supervisor.toPromptContext()}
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
      final speakRes = await bridge.speak(text);
      if (speakRes['ok'] == false && _voiceCallMode && !_disposed) {
        unawaited(Future<void>.delayed(const Duration(milliseconds: 260), () {
          if (_voiceCallMode && !_busy && _voice.phase != VoicePhase.listening && !_disposed) {
            unawaited(handleMicButtonTap());
          }
        }));
      }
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
    promptEngine.removeListener(_safeNotify);
    supervisor.removeListener(_safeNotify);
    collaboration.removeListener(_safeNotify);
    reminders.removeListener(_safeNotify);
    scheduler.dispose();
    delegation.dispose();
    business.dispose();
    evolution.dispose();
    promptEngine.dispose();
    supervisor.dispose();
    collaboration.dispose();
    reminders.dispose();
    super.dispose();
  }
}
