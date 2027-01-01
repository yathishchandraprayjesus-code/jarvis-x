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
import 'intent_engine.dart';
import 'models.dart';
import 'native_bridge.dart';
import 'proactive_monitor.dart';
import 'reminder_engine.dart';
import 'resource_scheduler.dart';
import '../ui/jarvis_theme.dart';
import 'tool_registry.dart';

class AssistantProject {
  const AssistantProject({
    required this.id,
    required this.name,
    this.storefrontUrl = '',
    this.notes = '',
  });

  final String id;
  final String name;
  final String storefrontUrl;
  final String notes;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'storefront_url': storefrontUrl,
        'notes': notes,
      };

  factory AssistantProject.fromJson(Map<String, dynamic> map) => AssistantProject(
        id: map['id']?.toString() ?? 'proj_default',
        name: map['name']?.toString() ?? 'Untitled Project',
        storefrontUrl: map['storefront_url']?.toString() ?? '',
        notes: map['notes']?.toString() ?? '',
      );
}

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
  List<AssistantProject> _projects = [];
  String _activeProjectId = 'grace_of_lord';
  PendingInteraction? _pendingInteraction;
  String _lastErrorMessage = '';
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
  List<AssistantProject> get projects => List.unmodifiable(_projects);
  String get activeProjectId => _activeProjectId;
  AssistantProject get activeProject => _projects.firstWhere(
        (p) => p.id == _activeProjectId,
        orElse: () => _projects.isNotEmpty
            ? _projects.first
            : AssistantProject(
                id: 'grace_of_lord',
                name: 'GRACE OF LORD',
                storefrontUrl: business.storefrontUrl,
              ),
      );
  PendingInteraction? get pendingInteraction => _pendingInteraction;
  String get lastErrorMessage => _lastErrorMessage;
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
      bridge.getSetting('active_project_id'),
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
    final savedProjId = (results[11] as String?)?.trim() ?? '';
    _loadProjectsFromMemories(savedProjId);
    await supervisor.resolveOverdueDecisions();
    await reminders.processDueReminders();
    _safeNotify();
  }

  void _loadProjectsFromMemories(String savedActiveId) {
    final row = _memories.where((m) => m['key_name'] == 'projects_v1').firstOrNull;
    final parsed = <AssistantProject>[];
    if (row != null) {
      try {
        final raw = jsonDecode(row['content']?.toString() ?? '[]');
        if (raw is List) {
          for (final item in raw.whereType<Map>()) {
            parsed.add(AssistantProject.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ));
          }
        }
      } catch (_) {}
    }
    if (parsed.isEmpty) {
      parsed.add(AssistantProject(
        id: 'grace_of_lord',
        name: 'GRACE OF LORD',
        storefrontUrl: business.storefrontUrl,
        notes: 'Primary Christian streetwear brand (USA/UK, zero budget)',
      ));
    }
    _projects = parsed;
    _activeProjectId = parsed.any((p) => p.id == savedActiveId) ? savedActiveId : parsed.first.id;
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

  Future<AssistantProject> createProject(
    String name, {
    String storefrontUrl = '',
    String notes = '',
  }) async {
    final cleanName = name.trim();
    final id = 'proj_${DateTime.now().millisecondsSinceEpoch}';
    final proj = AssistantProject(
      id: id,
      name: cleanName.isEmpty ? 'Untitled Project' : cleanName,
      storefrontUrl: storefrontUrl.trim(),
      notes: notes.trim(),
    );
    _projects = [..._projects, proj];
    _activeProjectId = id;
    await _persistProjects();
    if (proj.storefrontUrl.startsWith('https://')) {
      await business.saveStorefrontUrl(proj.storefrontUrl);
    }
    _safeNotify();
    return proj;
  }

  Future<bool> setActiveProject(String id) async {
    final target = _projects.where((p) => p.id == id).firstOrNull;
    if (target == null) return false;
    _activeProjectId = target.id;
    await bridge.putSetting('active_project_id', target.id);
    if (target.storefrontUrl.startsWith('https://')) {
      await business.saveStorefrontUrl(target.storefrontUrl);
    }
    _safeNotify();
    return true;
  }

  Future<bool> deleteProject(String id) async {
    if (_projects.length <= 1) return false;
    final before = _projects.length;
    _projects = _projects.where((p) => p.id != id).toList();
    if (_projects.length == before) return false;
    if (_activeProjectId == id) {
      _activeProjectId = _projects.first.id;
      await bridge.putSetting('active_project_id', _activeProjectId);
    }
    await _persistProjects();
    _safeNotify();
    return true;
  }

  Future<void> _persistProjects() async {
    await bridge.saveMemory(
      'projects_v1',
      jsonEncode(_projects.map((p) => p.toJson()).toList()),
      memoryType: 'system',
    );
    await bridge.putSetting('active_project_id', _activeProjectId);
    _memories = await bridge.searchMemories('', limit: 40);
  }

  void clearLastError() {
    _lastErrorMessage = '';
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
      _lastErrorMessage = e.toString();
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
        final errCode = response['error_code']?.toString() ?? 'AI_ERROR';
        final errMsg = response['error_message']?.toString() ?? 'Request failed.';
        _lastErrorMessage = '$errCode: $errMsg';
        final recoverable = errCode == 'NETWORK_ERROR' ||
            errCode == 'TIMEOUT' ||
            errCode == 'AI_NOT_CONFIGURED' ||
            errCode.startsWith('HTTP_5') ||
            errCode == 'HTTP_429';
        if (step == 0 && recoverable) {
          final planned = IntentEngine.plan(
            text,
            pending: _pendingInteraction,
            hasPausedOrIncomplete: _hasPausedOrIncomplete(),
          );
          if (planned.isNotEmpty && planned.every((p) => p.isActionable)) {
            await _handleDirectLocalCommand(
              text,
              fromVoice: fromVoice,
              offlineNote: 'AI temporarily unreachable ($errCode) — ran locally.',
            );
            return;
          }
        }
        finalText = errMsg;
        badge = errCode;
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

  bool _hasPausedOrIncomplete() =>
      scheduler.tasks.any((t) => t.status == TaskStatus.paused && scheduler.canRetryTask(t)) ||
      delegation.workflows.any((w) => w.stage != DelegationStage.completed);

  Future<void> _handleDirectLocalCommand(
    String text, {
    required bool fromVoice,
    bool allowAutomations = true,
    String? offlineNote,
  }) async {
    final shouldSpeak = (fromVoice || _voiceCallMode) && _speakReplies;
    final steps = IntentEngine.plan(
      text,
      pending: _pendingInteraction,
      hasPausedOrIncomplete: _hasPausedOrIncomplete(),
    );

    if (steps.isEmpty) {
      await _appendPersistedAssistant(
        'I didn\'t catch a command. Tell me what you want to open, message, create, or check.',
        badge: 'Listening',
        speak: shouldSpeak,
      );
      return;
    }

    if (steps.length == 1) {
      await _executeIntent(
        steps.first,
        allowAutomations: allowAutomations,
        shouldSpeak: shouldSpeak,
        offlineNote: offlineNote,
      );
      return;
    }

    // Safe multi-step execution (e.g. "Open Canva and check orders").
    final summaries = <String>[];
    String lastBadge = 'Multi-step done';
    int? verifyExportSince;
    for (final step in steps) {
      final out = await _executeIntent(
        step,
        allowAutomations: allowAutomations,
        shouldSpeak: false,
        emitMessage: false,
      );
      summaries.add(out.message);
      if (out.badge != null && out.badge!.isNotEmpty) lastBadge = out.badge!;
      if (out.verifyExportSinceMs != null) verifyExportSince = out.verifyExportSinceMs;
    }
    final combined = [
      if (offlineNote != null && offlineNote.isNotEmpty) offlineNote,
      for (var i = 0; i < summaries.length; i++) '${i + 1}. ${summaries[i]}',
    ].join('\n');
    await _appendPersistedAssistant(
      combined,
      badge: '${steps.length} steps • $lastBadge',
      verifyExportSinceMs: verifyExportSince,
      speak: shouldSpeak,
    );
  }

  Future<({String message, String? badge, int? verifyExportSinceMs})> _executeIntent(
    ParsedIntent intent, {
    required bool allowAutomations,
    required bool shouldSpeak,
    bool emitMessage = true,
    String? offlineNote,
  }) async {
    final text = intent.rawText;
    final norm = intent.normalizedText;
    final lower = norm.toLowerCase();
    final slots = intent.slots;

    Future<({String message, String? badge, int? verifyExportSinceMs})> reply(
      String message, {
      String? badge,
      ApprovalRequest? approval,
      int? verifyExportSinceMs,
      bool keepPending = false,
    }) async {
      if (!keepPending) _pendingInteraction = null;
      final finalMsg = (offlineNote != null && offlineNote.isNotEmpty && emitMessage)
          ? '$offlineNote\n$message'
          : message;
      if (emitMessage) {
        await _appendPersistedAssistant(
          finalMsg,
          badge: badge,
          approval: approval,
          verifyExportSinceMs: verifyExportSinceMs,
          speak: shouldSpeak,
        );
      }
      return (message: message, badge: badge, verifyExportSinceMs: verifyExportSinceMs);
    }

    switch (intent.kind) {
      case IntentKind.runAutomations:
        if (!allowAutomations) {
          return reply('Skipped nested automation trigger to avoid recursion.', badge: 'Guarded');
        }
        _automations = await bridge.listAutomations(limit: 30);
        final active = _automations.where((a) {
          final flag = a['is_active'];
          return flag == 1 || flag == true || flag == '1';
        }).toList();
        if (active.isEmpty) {
          return reply('No active saved automations found.', badge: 'No automations');
        }
        final ran = <String>[];
        for (final a in active) {
          final id = a['id']?.toString() ?? '';
          final cmd = a['command']?.toString().trim() ?? '';
          final name = a['name']?.toString().trim().isNotEmpty == true ? a['name'].toString().trim() : cmd;
          if (cmd.isEmpty) continue;
          await _handleDirectLocalCommand(cmd, fromVoice: false, allowAutomations: false);
          if (id.isNotEmpty) await bridge.recordAutomationRun(id);
          ran.add(name);
        }
        _automations = await bridge.listAutomations(limit: 30);
        _safeNotify();
        return reply('Ran ${ran.length} automation(s): ${ran.join(', ')}.', badge: 'Automations ran');

      case IntentKind.reminderSet:
        final parsedRem = ReminderEngine.parseReminderPhrase(text);
        if (parsedRem == null) {
          return reply(
            'Tell me the time and task — for example: "Remind me in 15 minutes to check orders".',
            badge: 'Time needed',
          );
        }
        final dueUtc = DateTime.now().toUtc().add(parsedRem.delay);
        final item = await reminders.scheduleReminder(
          title: parsedRem.command,
          command: parsedRem.command,
          dueAtUtc: dueUtc,
        );
        return reply(
          'Saved reminder "${item.title}" for ${parsedRem.delay.inMinutes >= 1 ? '${parsedRem.delay.inMinutes}m' : '${parsedRem.delay.inSeconds}s'} from now.'
          '${item.requiresUnlockedScreen ? ' Note: needs unlocked screen to launch apps.' : ''}',
          badge: 'Reminder set',
        );

      case IntentKind.listReminders:
        final res = await tools.dispatch('list_reminders', {});
        return reply(res.payload['reason']?.toString() ?? 'Checked reminders.', badge: 'Reminders');

      case IntentKind.fixJarvisX:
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
          return reply(
            'Collected live diagnostics and started ChatGPT <-> Antigravity staging. ${collab.payload['reason'] ?? ''}\n\n$packet',
            badge: collab.statusBadge,
          );
        }
        final chatgptInstalled = _aiApps.any((a) => a['key'] == 'chatgpt' && a['installed'] == true);
        if (chatgptInstalled) {
          final res = await tools.dispatch('ask_chatgpt_review', {'prompt': packet});
          return reply(
            'Collected live diagnostics and sent to ChatGPT (${res.payload['status'] ?? 'checked'}). ${res.payload['reason'] ?? ''}\n\n$packet',
            badge: res.statusBadge,
          );
        }
        return reply(
          'Saved live JARVIS X diagnostic packet (no paired PC Companion or native ChatGPT app detected — no external reply fabricated).\n\n$packet',
          badge: 'Diagnostics ready',
        );

      case IntentKind.museReview:
        final diagInfo = await _buildJarvisDevDiagnosticPacket();
        final reviewPrompt = 'Please perform an honest engineering review of this live JARVIS X status snapshot. '
            'Identify reliability, UX, multitasking, and verification gaps without inventing device test results:\n${diagInfo.packet}';
        final res = await tools.dispatch('open_muse_workflow', {'prompt': reviewPrompt});
        return reply(
          'Prepared factual Muse review packet (${res.payload['status'] ?? 'staged'}). No Muse response was fabricated.\n${res.payload['reason'] ?? ''}',
          badge: res.statusBadge,
        );

      case IntentKind.batchVideoCampaign:
        final count = int.tryParse(slots['video_count'] ?? '') ?? IntentEngine.parseVideoCount(lower);
        final platform = slots['platform'] ?? IntentEngine.detectSocialPlatform(lower);
        final res = await tools.dispatch('plan_batch_video_campaign', {
          'objective': slots['objective'] ?? text,
          'video_count': count,
          'platform': platform,
        });
        return reply(
          res.payload['reason']?.toString() ?? 'Planned $count-video campaign for $platform.',
          badge: res.statusBadge,
        );

      case IntentKind.socialPost:
        final platform = slots['platform'] ?? 'instagram';
        final extraCaption = (slots['caption'] ?? '').trim();
        final caption = extraCaption.isNotEmpty
            ? extraCaption
            : (delegation.workflows.firstOrNull?.contentPack.isNotEmpty == true
                ? delegation.workflows.first.contentPack
                : '${activeProject.name} — premium Christian streetwear. ${business.storefrontUrl}');
        final latestAsset = _mediaAssets.isNotEmpty ? _mediaAssets.first['name']?.toString() : null;
        final res = await tools.dispatch('open_social_post_workflow', {
          'platform': platform,
          'caption': caption,
          if (latestAsset != null && latestAsset.isNotEmpty) 'media_filename': latestAsset,
        });
        return reply(
          '${res.payload['reason'] ?? 'Prepared social post draft.'} (Not marked published until you confirm in $platform.)',
          badge: res.statusBadge,
        );

      case IntentKind.mediaLibrary:
        final res = await tools.dispatch('list_media_assets', {});
        _mediaAssets = await bridge.listWorkspaceAssets();
        _safeNotify();
        return reply(res.payload['reason']?.toString() ?? 'Checked media library.', badge: res.statusBadge);

      case IntentKind.rememberMemory:
        final key = slots['key'] ?? 'note';
        final content = slots['content'] ?? '';
        if (content.isEmpty) return reply('What would you like me to remember?', badge: 'Detail needed');
        await saveUserMemory(key, content);
        return reply('Remembered "$key": $content.', badge: 'Memory saved');

      case IntentKind.recallMemory:
        _memories = await bridge.searchMemories('', limit: 40);
        final userMems = _memories.where((m) {
          final k = (m['key_name']?.toString() ?? '').toLowerCase();
          return !k.endsWith('_v1') &&
              !k.startsWith('evolution_') &&
              !k.startsWith('prompt_profile') &&
              !k.startsWith('delegation_') &&
              !k.startsWith('task_checkpoint') &&
              !k.startsWith('business_') &&
              !k.startsWith('jarvis_policy');
        }).toList();
        if (userMems.isEmpty) {
          return reply('No custom memories saved yet. Say "Remember that ..." to save one.', badge: 'Memory');
        }
        final lines = userMems.take(10).map((m) => '• ${m['key_name']}: ${m['content']}').join('\n');
        return reply('Saved memories (${userMems.length}):\n$lines', badge: 'Memory');

      case IntentKind.forgetMemory:
        final q = (slots['query'] ?? '').toLowerCase();
        final match = _memories.where((m) {
          final k = (m['key_name']?.toString() ?? '').toLowerCase();
          final v = (m['content']?.toString() ?? '').toLowerCase();
          return !k.endsWith('_v1') && (k.contains(q) || v.contains(q));
        }).firstOrNull;
        if (match == null) return reply('No saved memory matched "$q".', badge: 'Not found');
        await deleteUserMemory(match['id']?.toString() ?? '');
        return reply('Removed memory "${match['key_name']}".', badge: 'Memory deleted');

      case IntentKind.listTasks:
        final active = scheduler.activeTasks;
        if (active.isEmpty && delegation.workflows.where((w) => w.stage.name == 'working').isEmpty) {
          return reply('No active tasks right now (${scheduler.tasks.length} in history).', badge: 'Tasks');
        }
        final lines = active.take(6).map((t) => '• ${t.title} [${t.status.name}] ${t.stepLabel}'.trim()).join('\n');
        return reply('Active tasks (${active.length}):\n$lines', badge: 'Tasks');

      case IntentKind.taskHistory:
        final done = scheduler.tasks.where((t) => t.status.isTerminal).take(8).toList();
        if (done.isEmpty) return reply('No completed or cancelled tasks recorded yet.', badge: 'History');
        final lines = done.map((t) => '• [${t.status.name}] ${t.title}').join('\n');
        return reply('Recent task history (${done.length}):\n$lines', badge: 'History');

      case IntentKind.listErrors:
        final failed = scheduler.tasks.where((t) => t.status == TaskStatus.failed).toList();
        final lines = <String>[
          if (_lastErrorMessage.isNotEmpty) '• Last error: $_lastErrorMessage',
          for (final t in failed.take(5)) '• Task "${t.title}": ${t.errorMessage.isEmpty ? t.stepLabel : t.errorMessage}',
        ];
        if (lines.isEmpty) return reply('No recorded errors or failed tasks right now.', badge: 'Healthy');
        return reply('Errors found:\n${lines.join('\n')}', badge: 'Errors');

      case IntentKind.cancelTask:
        final q = (slots['query'] ?? '').toLowerCase();
        final target = scheduler.activeTasks.where((t) => t.title.toLowerCase().contains(q) || t.id.toLowerCase() == q).firstOrNull;
        if (target == null) return reply('No active task matched "$q".', badge: 'Not found');
        await scheduler.cancelTask(target.id);
        return reply('Cancelled task "${target.title}".', badge: 'Cancelled');

      case IntentKind.projectManage:
        final action = slots['action'] ?? 'list';
        final name = (slots['name'] ?? '').trim();
        if (action == 'create' && name.isNotEmpty) {
          final p = await createProject(name);
          return reply('Created and switched to project "${p.name}".', badge: 'Project created');
        }
        if (action == 'switch' && name.isNotEmpty) {
          final target = _projects.where((p) => p.name.toLowerCase().contains(name.toLowerCase())).firstOrNull;
          if (target == null) return reply('No project matched "$name".', badge: 'Not found');
          await setActiveProject(target.id);
          return reply('Switched active project to "${target.name}".', badge: 'Project switched');
        }
        final lines = _projects.map((p) => '${p.id == _activeProjectId ? '• [Active] ' : '• '}${p.name}').join('\n');
        return reply('Projects:\n$lines', badge: 'Projects');

      case IntentKind.fixEverything:
        final diag = await tools.dispatch('run_self_diagnosis', {});
        final retried = <String>[];
        for (final t in scheduler.tasks.where((t) => t.status == TaskStatus.failed && scheduler.canRetryTask(t)).toList()) {
          if (await scheduler.resumeTask(t.id)) retried.add(t.title);
        }
        final permIssues = permissions.where((p) => p.isRebindNeeded || p.isPermanentlyDenied).map((p) => p.title).toList();
        final propCount = (diag.payload['proposals'] as List?)?.length ?? 0;
        return reply(
          'Self-diagnosis found $propCount proposal(s). Retried ${retried.length} recoverable task(s).'
          '${permIssues.isNotEmpty ? ' Needs manual Android Settings action: ${permIssues.join(', ')}.' : ''}',
          badge: 'Diagnosis done',
        );

      case IntentKind.makeProfessional:
        final res = await tools.dispatch('improve_latest_workflow', {
          'feedback': 'Make tone, structure, typography, and creative quality more professional, refined, and cohesive.',
        });
        return reply(res.payload['reason']?.toString() ?? 'Refined latest workflow.', badge: res.statusBadge);

      case IntentKind.askChatgpt:
        final customQ = (slots['prompt'] ?? '').trim();
        final objective = customQ.isNotEmpty
            ? customQ
            : (delegation.workflows.firstOrNull?.objective.isNotEmpty == true
                ? delegation.workflows.first.objective
                : 'Review my active ${activeProject.name} campaign and suggest the single highest-impact improvement.');
        final res = await tools.dispatch('ask_chatgpt_review', {'prompt': objective});
        return reply(res.payload['reason']?.toString() ?? 'Checked ChatGPT.', badge: res.statusBadge);

      case IntentKind.antigravityHandoff:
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
        return reply(res.payload['reason']?.toString() ?? 'Prepared Antigravity PC handoff.', badge: res.statusBadge);

      case IntentKind.checkEverything:
        final briefing = await _buildLiveBriefing();
        final diag = await tools.dispatch('run_self_diagnosis', {});
        final sup = await tools.dispatch('get_supervisor_report', {});
        final props = (diag.payload['proposals'] as List?)?.length ?? 0;
        final pc = await bridge.pcCommand(action: 'system_status');
        final pcNote = pc['ok'] == true ? 'PC online' : 'PC offline/unconfigured';
        return reply(
          '$briefing Permissions: $grantedPermissionCount granted, $missingPermissionCount missing, $restrictedPermissionCount restricted. $pcNote. $props diagnostic proposal(s). ${sup.payload['reason']}',
          badge: 'Full check',
        );

      case IntentKind.findContact:
        final q = (slots['name'] ?? '').trim();
        final res = await tools.dispatch('resolve_contact', {'name': q});
        if (res.payload['ok'] != true) {
          return reply(res.payload['reason']?.toString() ?? 'Contacts permission needed.', badge: 'Contacts needed');
        }
        final matches = (res.payload['matches'] as List?)?.whereType<Map>().toList() ?? [];
        if (matches.isEmpty) {
          return reply('No contact matched "$q" (partial, alias, nickname, and phonetic search checked).', badge: 'No match');
        }
        final formatted = matches.take(5).map((m) {
          final r = m['match_reason']?.toString() ?? '';
          final sc = m['score'];
          return '• ${m['name']} (${m['phone']})${r.isNotEmpty || sc != null ? ' [$r ${sc ?? ''}%]'.trimRight() : ''}';
        }).join('\n');
        return reply('Matches for "$q":\n$formatted', badge: 'Contact found');

      case IntentKind.messageContact:
        final targetName = (slots['contact_name'] ?? '').trim();
        final phoneOverride = (slots['phone_number'] ?? '').trim();
        final body = (slots['message'] ?? '').trim();
        final channel = slots['channel'] ?? 'whatsapp';
        if (body.isEmpty) {
          // Resolve real contact FIRST so we verify existence/disambiguate before asking for text.
          if (phoneOverride.isEmpty) {
            final lookup = await bridge.resolveContacts(targetName);
            if (lookup['ok'] != true) {
              return reply(lookup['reason']?.toString() ?? 'Contacts permission required.', badge: 'Contacts needed');
            }
            final matches = (lookup['matches'] as List?)?.whereType<Map>().toList() ?? [];
            if (matches.isEmpty) {
              return reply('No contact matched "$targetName". Try a different spelling or open Contacts.', badge: 'No match');
            }
            final ambiguous = lookup['ambiguous'] == true || matches.length > 1;
            final topScore = (matches.first['score'] as num?)?.toInt() ?? 100;
            if (ambiguous || topScore < 75) {
              final cands = matches.take(5).map((m) => Map<String, dynamic>.from(m)).toList();
              _pendingInteraction = PendingInteraction(
                kind: PendingInteractionKind.contactChoice,
                originalAction: 'message',
                targetName: targetName,
                channel: channel,
                candidates: cands,
              );
              final list = cands.asMap().entries.map((e) => '${e.key + 1}. ${e.value['name']} (${e.value['phone']})').join(', ');
              return reply('Multiple matches for "$targetName": $list. Reply with the number or full name.', badge: 'Pick contact', keepPending: true);
            }
            final resolvedName = matches.first['name']?.toString() ?? targetName;
            final resolvedPhone = matches.first['phone']?.toString() ?? '';
            _pendingInteraction = PendingInteraction(
              kind: PendingInteractionKind.messageBody,
              originalAction: 'message',
              targetName: resolvedName,
              targetPhone: resolvedPhone,
              channel: channel,
            );
            return reply('Got $resolvedName ($resolvedPhone). What should I send on ${channel == 'sms' ? 'SMS' : 'WhatsApp'}?', badge: 'Message needed', keepPending: true);
          }
          _pendingInteraction = PendingInteraction(
            kind: PendingInteractionKind.messageBody,
            originalAction: 'message',
            targetName: targetName,
            targetPhone: phoneOverride,
            channel: channel,
          );
          return reply('What should I send to $targetName on ${channel == 'sms' ? 'SMS' : 'WhatsApp'}?', badge: 'Message needed', keepPending: true);
        }
        final toolName = channel == 'sms' ? 'send_sms_draft' : 'send_whatsapp_message';
        final res = await tools.dispatch(toolName, {
          'contact_name': targetName,
          if (phoneOverride.isNotEmpty) 'phone_number': phoneOverride,
          'message': body,
        });
        if (res.payload['status'] == 'AMBIGUOUS_CONTACT') {
          final cands = (res.payload['matches'] as List?)?.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() ?? [];
          _pendingInteraction = PendingInteraction(
            kind: PendingInteractionKind.contactChoice,
            originalAction: 'message',
            targetName: targetName,
            pendingBody: body,
            channel: channel,
            candidates: cands,
          );
          return reply(res.payload['reason']?.toString() ?? 'Pick which contact to message.', badge: res.statusBadge, keepPending: true);
        }
        return reply(
          res.payload['reason']?.toString() ?? 'Prepared ${channel == 'sms' ? 'SMS' : 'WhatsApp'} message for $targetName.',
          badge: res.statusBadge,
          approval: res.approval,
        );

      case IntentKind.callContact:
        final target = (slots['contact_name'] ?? '').trim();
        final phoneOverride = (slots['phone_number'] ?? '').trim();
        final res = await tools.dispatch('dial_contact', {
          'contact_name': target,
          if (phoneOverride.isNotEmpty) 'phone_number': phoneOverride,
        });
        if (res.payload['status'] == 'AMBIGUOUS_CONTACT') {
          final cands = (res.payload['matches'] as List?)?.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() ?? [];
          _pendingInteraction = PendingInteraction(
            kind: PendingInteractionKind.contactChoice,
            originalAction: 'call',
            targetName: target,
            candidates: cands,
          );
          return reply(res.payload['reason']?.toString() ?? 'Pick which contact to call.', badge: res.statusBadge, keepPending: true);
        }
        return reply(res.payload['reason']?.toString() ?? 'Opened dialer.', badge: res.statusBadge);

      case IntentKind.marketingCampaign:
        final res = await tools.dispatch('run_grace_of_lord_marketing', {
          'objective': slots['objective'] ?? text,
          'include_video': slots['include_video'] != 'false',
        });
        return reply(res.payload['reason']?.toString() ?? 'Started campaign workflow.', badge: res.statusBadge);

      case IntentKind.approvePending:
        final pendingApprovalMsg = _messages.reversed.where((m) => m.approval != null && m.approvalDecision == null).firstOrNull;
        if (pendingApprovalMsg != null) {
          await resolveApproval(pendingApprovalMsg.approval!, approved: true);
          return (message: 'Approved pending action.', badge: 'Approved', verifyExportSinceMs: null);
        }
        final pausedTask = scheduler.tasks.where((t) => t.status == TaskStatus.paused && scheduler.canRetryTask(t)).firstOrNull;
        if (pausedTask != null) {
          await scheduler.resumeTask(pausedTask.id);
          return reply('Resumed "${pausedTask.title}".', badge: 'Resumed');
        }
        final res = await tools.dispatch('continue_latest_workflow', {});
        return reply(res.payload['reason']?.toString() ?? 'No pending approval or paused task found.', badge: res.statusBadge);

      case IntentKind.rejectPending:
        if (slots['clear_pending'] == '1') {
          return reply('Cancelled that request.', badge: 'Cancelled');
        }
        final pendingApprovalMsg = _messages.reversed.where((m) => m.approval != null && m.approvalDecision == null).firstOrNull;
        if (pendingApprovalMsg != null) {
          await resolveApproval(pendingApprovalMsg.approval!, approved: false);
          return (message: 'Cancelled pending action.', badge: 'Cancelled', verifyExportSinceMs: null);
        }
        return reply('Nothing pending to cancel.', badge: 'Idle');

      case IntentKind.continueWork:
        if (slots['retry_hint'] == '1') {
          final diag = await tools.dispatch('run_self_diagnosis', {});
          final failedTask = scheduler.tasks.where((t) => t.status == TaskStatus.failed && scheduler.canRetryTask(t)).firstOrNull;
          if (failedTask != null) {
            await scheduler.resumeTask(failedTask.id);
            return reply(
              'I\'m on it — retried "${failedTask.title}" and ran self-diagnosis (${(diag.payload['proposals'] as List?)?.length ?? 0} proposal(s)).',
              badge: 'Retried task',
            );
          }
          final latestWf = delegation.workflows.firstOrNull;
          if (latestWf != null && latestWf.stage != DelegationStage.completed) {
            final cont = await tools.dispatch('continue_latest_workflow', {});
            return reply(cont.payload['reason']?.toString() ?? 'Checked latest workflow.', badge: cont.statusBadge);
          }
          return reply(
            'Nothing looks stuck right now — self-diagnosis found ${(diag.payload['proposals'] as List?)?.length ?? 0} proposal(s).',
            badge: 'Diagnosis done',
          );
        }
        final resumedIds = <String>[];
        for (final t in scheduler.tasks.where((t) => t.status == TaskStatus.paused && scheduler.canRetryTask(t)).toList()) {
          if (await scheduler.resumeTask(t.id)) resumedIds.add(t.title);
        }
        final res = await tools.dispatch('continue_latest_workflow', {});
        final msg = resumedIds.isNotEmpty
            ? 'Resumed ${resumedIds.length} paused task(s). ${res.payload['reason']}'
            : (res.payload['reason']?.toString() ?? 'Checked active workflows.');
        return reply(msg, badge: res.statusBadge);

      case IntentKind.improveWork:
        final critique = (slots['feedback'] ?? '').trim();
        final res = await tools.dispatch('improve_latest_workflow', {
          if (critique.isNotEmpty) 'feedback': critique,
        });
        return reply(res.payload['reason']?.toString() ?? 'Improved latest campaign.', badge: res.statusBadge);

      case IntentKind.useMuse:
        final latestWf = delegation.workflows.firstOrNull;
        final promptGoal = latestWf?.objective.isNotEmpty == true
            ? latestWf!.objective
            : 'Research organic zero-budget USA and UK buyer interests for ${activeProject.name}';
        final res = await tools.dispatch('send_prompt_to_ai_app', {
          'app_key': 'muse',
          'prompt': promptGoal,
          'task_type': 'research',
        });
        return reply(res.payload['reason']?.toString() ?? 'Attempted Muse interaction.', badge: res.statusBadge);

      case IntentKind.createImage:
        final latestProd = await bridge.getLatestProduct();
        final spec = promptEngine.customizePrompt(
          rawInstruction: text,
          taskType: 'image_design',
          targetTool: promptEngine.preferredDesignTool,
          productSummary: latestProd['ok'] == true
              ? '${latestProd['title']} (${latestProd['price'] ?? ''} ${latestProd['currency'] ?? ''})'.trim()
              : null,
          hasRealProductPhoto: latestProd['local_image_filename']?.toString().isNotEmpty == true || _mediaAssets.isNotEmpty,
          storefrontUrl: business.storefrontUrl,
        );
        final toolName = promptEngine.preferredDesignTool == 'adobe_express'
            ? 'open_adobe_express_workflow'
            : 'open_canva_workflow';
        final res = await tools.dispatch(toolName, {'brief': spec.customizedPrompt});
        return reply(
          res.payload['reason']?.toString() ?? 'Prepared design workflow.',
          badge: res.statusBadge,
          verifyExportSinceMs: res.verifyExportSinceMs,
        );

      case IntentKind.createVideo:
        final latestProd = await bridge.getLatestProduct();
        final spec = promptEngine.customizePrompt(
          rawInstruction: text,
          taskType: 'video_generation',
          targetTool: 'google_flow',
          productSummary: latestProd['ok'] == true
              ? '${latestProd['title']} (${latestProd['price'] ?? ''} ${latestProd['currency'] ?? ''})'.trim()
              : null,
          hasRealProductPhoto: latestProd['local_image_filename']?.toString().isNotEmpty == true || _mediaAssets.isNotEmpty,
          storefrontUrl: business.storefrontUrl,
        );
        final res = await tools.dispatch('open_google_flow_workflow', {'prompt': spec.customizedPrompt});
        return reply(
          res.payload['reason']?.toString() ?? 'Prepared video workflow in Google Flow.',
          badge: res.statusBadge,
          verifyExportSinceMs: res.verifyExportSinceMs,
        );

      case IntentKind.checkOrders:
        final res = await tools.dispatch('check_fourthwall_orders', {});
        return reply(res.payload['reason']?.toString() ?? 'Checked Fourthwall dashboard and storefront.', badge: res.statusBadge);

      case IntentKind.findCustomers:
        final audit = await business.runAudit();
        final gaps = business.diagnoseZeroOrders(audit);
        final res = await tools.dispatch('run_grace_of_lord_marketing', {
          'objective': 'Find genuine organic zero-budget USA and UK customers for ${activeProject.name}. Fix gaps: ${gaps.take(2).join('; ')}',
          'include_video': false,
        });
        return reply(
          '${res.payload['reason']} Store conversion findings: ${gaps.take(2).join(' | ')}',
          badge: res.statusBadge,
        );

      case IntentKind.callMeReport:
        final briefing = await _buildLiveBriefing();
        final phone = promptEngine.reportPhoneNumber.trim();
        if (phone.isEmpty) {
          return reply(
            'No report phone number configured yet — add yours in Settings -> Operator & Preferences. Live briefing: $briefing',
            badge: 'Phone unset',
          );
        }
        final res = await tools.dispatch('dial_contact', {'phone_number': phone, 'contact_name': 'Report Call'});
        return reply('${res.payload['reason']} Briefing: $briefing', badge: res.statusBadge);

      case IntentKind.liveBriefing:
        return reply(await _buildLiveBriefing(), badge: 'Live briefing');

      case IntentKind.contentPack:
        final res = await tools.dispatch('generate_social_content_pack', {'objective': text});
        return reply(res.payload['reason']?.toString() ?? 'Prepared draft content pack.', badge: res.statusBadge);

      case IntentKind.pcStatus:
        final res = await tools.dispatch('pc_status', {});
        return reply(
          res.payload['ok'] == true
              ? 'PC online: ${res.payload['os']} (${res.payload['disk_free_gb']} GB free).'
              : (res.payload['reason']?.toString() ?? 'PC Companion unreachable.'),
          badge: res.statusBadge,
        );

      case IntentKind.dialogCheck:
        final res = await tools.dispatch('detect_dialogs_and_errors', {});
        return reply(
          res.payload['ok'] == true
              ? 'Dialog active: ${res.payload['is_dialog']}. Errors: ${(res.payload['errors'] as List?)?.length ?? 0}.'
              : (res.payload['reason']?.toString() ?? 'Could not inspect dialogs.'),
          badge: res.payload['is_dialog'] == true ? 'Dialog found' : 'Screen checked',
        );

      case IntentKind.screenInspect:
        final res = await tools.dispatch('inspect_screen', {});
        if (res.payload['ok'] != true) {
          return reply(res.payload['reason']?.toString() ?? 'Enable Device Control (Accessibility) to inspect the screen.', badge: 'Screen off');
        }
        final pkg = res.payload['active_package']?.toString() ?? 'unknown';
        final elements = (res.payload['elements'] as List?)?.whereType<Map>().toList() ?? [];
        final preview = elements.map((e) => e['text']?.toString() ?? '').where((s) => s.trim().isNotEmpty).take(6).join(' | ');
        return reply('Active app: $pkg.${preview.isNotEmpty ? ' Visible text: $preview' : ''}', badge: 'Screen read');

      case IntentKind.creativeTool:
        final tool = slots['tool'] ?? 'canva';
        final brief = slots['brief'] ?? text;
        return switch (tool) {
          'adobe_express' => await () async {
              final r = await tools.dispatch('open_adobe_express_workflow', {'brief': brief});
              return reply(r.payload['reason']?.toString() ?? 'Checked Adobe Express.', badge: r.statusBadge, verifyExportSinceMs: r.verifyExportSinceMs);
            }(),
          'google_flow' => await () async {
              final r = await tools.dispatch('open_google_flow_workflow', {'prompt': brief});
              return reply(r.payload['reason']?.toString() ?? 'Checked Google Flow.', badge: r.statusBadge, verifyExportSinceMs: r.verifyExportSinceMs);
            }(),
          'capcut' => await () async {
              final r = await tools.dispatch('open_capcut_workflow', {'brief': brief});
              return reply(r.payload['reason']?.toString() ?? 'Checked CapCut.', badge: r.statusBadge, verifyExportSinceMs: r.verifyExportSinceMs);
            }(),
          'muse' => await () async {
              final r = await tools.dispatch('open_muse_workflow', {'prompt': brief});
              return reply(r.payload['reason']?.toString() ?? 'Checked Muse.', badge: r.statusBadge);
            }(),
          _ => await () async {
              final r = await tools.dispatch('open_canva_workflow', {'brief': brief});
              return reply(r.payload['reason']?.toString() ?? 'Checked Canva.', badge: r.statusBadge, verifyExportSinceMs: r.verifyExportSinceMs);
            }(),
        };

      case IntentKind.mediaControl:
        final action = slots['action'] ?? 'pause';
        final res = await tools.dispatch('control_media', {'action': action});
        return reply(res.payload['reason']?.toString() ?? 'Updated media.', badge: res.statusBadge);

      case IntentKind.navigate:
        final action = slots['action'] ?? 'back';
        final res = await tools.dispatch('navigate_device', {'action': action});
        return reply(
          res.payload['ok'] == true ? (action == 'home' ? 'Returned home.' : 'Went back.') : (res.payload['reason']?.toString() ?? 'Could not navigate.'),
          badge: res.statusBadge,
        );

      case IntentKind.scroll:
        final dir = slots['direction'] ?? 'forward';
        final res = await tools.dispatch('scroll_screen', {'direction': dir});
        return reply(
          res.payload['verified'] == true ? (dir == 'backward' ? 'Scrolled up.' : 'Scrolled down.') : (res.payload['reason']?.toString() ?? 'Could not scroll.'),
          badge: res.statusBadge,
        );

      case IntentKind.openApp:
        final target = (slots['app_name'] ?? '').trim();
        final res = await tools.dispatch('open_app', {'app_name': target});
        return reply(res.payload['reason']?.toString() ?? 'Tried opening $target.', badge: res.statusBadge);

      case IntentKind.searchWeb:
        final q = (slots['query'] ?? text).trim();
        final res = await tools.dispatch('search_web', {'query': q});
        return reply(res.payload['reason']?.toString() ?? 'Opened search for "$q".', badge: res.statusBadge);

      case IntentKind.playMedia:
        final q = (slots['query'] ?? '').trim();
        final res = await tools.dispatch('play_media', {'query': q});
        return reply(res.payload['reason']?.toString() ?? 'Opened media search.', badge: res.statusBadge);

      case IntentKind.statusCheck:
        return reply(
          'Permissions: $grantedPermissionCount granted, $missingPermissionCount missing, $restrictedPermissionCount restricted. Screen Vision: ${_vision.active ? 'Sharing' : 'Off'}. Active tasks: ${scheduler.activeTasks.length}. Alerts: ${alerts.length}.',
          badge: 'Live status',
        );

      case IntentKind.greeting:
        return reply(
          'Hi! Ready to help with ${activeProject.name} or your phone tasks. What would you like to do?',
          badge: 'Ready',
        );

      case IntentKind.unknown:
        final isQuestion = RegExp(r'^(who|what|when|where|why|how)\b', caseSensitive: false).hasMatch(lower);
        if (isQuestion) {
          final res = await tools.dispatch('search_web', {'query': norm});
          return reply(
            'Opened web search for "$norm" because AI conversation is offline right now. ${res.payload['reason'] ?? ''}'.trim(),
            badge: 'Searched web',
          );
        }
        return reply(
          'I didn\'t match a specific action for "$norm" while AI conversation is offline. Say the exact action you want (for example, the app name to open, who to call/message, or "search $norm").',
          badge: 'Clarify',
        );
    }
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
