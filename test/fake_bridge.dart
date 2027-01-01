import 'dart:async';

import 'package:jarvis_x_android/core/models.dart';
import 'package:jarvis_x_android/core/native_bridge.dart';

class FakeJarvisBridge implements JarvisBridge {
  final StreamController<Map<String, dynamic>> eventController =
      StreamController<Map<String, dynamic>>.broadcast();

  final Map<String, String> settings = {};
  final List<ChatMessage> storedMessages = [];
  final List<AssistantTask> storedTasks = [];
  final List<String> auditActions = [];
  final List<String> calls = [];

  AiConfigStatus aiConfig = const AiConfigStatus(configured: false, mode: 'unconfigured');
  VoiceStatus voiceStatus = const VoiceStatus(micGranted: true, recognizerAvailable: true, ttsReady: true);
  ScreenVisionStatus visionStatus = const ScreenVisionStatus();
  List<PermissionItem> permissionsSnapshot = const [
    PermissionItem(
      key: 'microphone',
      title: 'Microphone',
      description: 'Mic',
      state: 'GRANTED',
      dismissed: false,
    ),
    PermissionItem(
      key: 'media',
      title: 'Photos & Videos',
      description: 'Media',
      state: 'PARTIAL_GRANTED',
      dismissed: false,
    ),
    PermissionItem(
      key: 'accessibility',
      title: 'Device Control',
      description: 'A11y',
      state: 'ENABLED_NOT_BOUND',
      dismissed: false,
    ),
  ];

  bool canvaInstalled = true;
  bool capCutInstalled = true;
  bool adobeExpressInstalled = true;
  bool? lastAttachScreenFrame;
  bool museInstalled = false;
  Map<String, dynamic> Function(String name, String contentsJson)? aiHandler;
  Map<String, dynamic> contactsResult = {
    'ok': true,
    'matches': [
      {'name': 'రాము', 'phone': '+919876543210'},
    ],
    'count': 1,
  };
  bool whatsappSentVerified = true;
  int lastExportCount = 0;

  Map<String, dynamic> phoneAiResult = {
    'ok': false,
    'status': 'AUTH_OR_CHECK_REQUIRED',
    'reason': 'Sign-in screen detected in Muse. Sign in manually first.',
  };
  Map<String, dynamic> Function(String appKey, String prompt)? phoneAiHandler;
  Map<String, dynamic>? scanExportsOverride;
  Map<String, dynamic> storefrontAuditResult = {
    'ok': true,
    'url': 'https://graceoflord.fourthwall.com',
    'sampled_products': [
      {
        'title': 'Faith Hoodie',
        'price': '45.00',
        'currency': 'USD',
        'local_image_filename': 'product_faith.jpg',
      },
    ],
    'issues': ['Homepage meta description is short.'],
    'reason': 'Audited storefront (HTTP 200), sampled 1 real product.',
  };

  final List<Map<String, dynamic>> storedAiApps = [
    {'app_key': 'muse', 'display_name': 'Muse', 'installed': true, 'status': 'INSTALLED'},
    {'app_key': 'canva', 'display_name': 'Canva', 'installed': true, 'status': 'INSTALLED'},
    {'app_key': 'adobe_express', 'display_name': 'Adobe Express', 'installed': true, 'status': 'INSTALLED'},
    {'app_key': 'google_flow', 'display_name': 'Google Flow', 'installed': false, 'status': 'WEB_VIA_CHROME'},
  ];
  final List<Map<String, dynamic>> storedOvernightQueues = [];
  final List<Map<String, dynamic>> storedProjectContexts = [];
  final List<Map<String, dynamic>> storedWebsiteMonitors = [];
  final List<Map<String, dynamic>> storedApprovals = [];
  final Set<String> storedResolvedApprovalIds = {};

  @override
  Stream<Map<String, dynamic>> get events => eventController.stream;

  @override
  Future<List<PermissionItem>> getPermissionsSnapshot() async => permissionsSnapshot;

  @override
  Future<List<PermissionItem>> requestPermission(String key) async {
    calls.add('requestPermission:$key');
    return permissionsSnapshot;
  }

  @override
  Future<void> dismissPermissionForSession(String key) async {
    calls.add('dismissPermission:$key');
  }

  @override
  Future<void> openPermissionSettings(String key) async {
    calls.add('openSettings:$key');
  }

  @override
  Future<VoiceStatus> getVoiceStatus() async => voiceStatus;

  @override
  Future<VoiceStatus> configureVoice({String? locale, double? rate}) async {
    voiceStatus = voiceStatus.copyWith(locale: locale, speechRate: rate);
    return voiceStatus;
  }

  @override
  Future<Map<String, dynamic>> startListening({String? locale}) async {
    calls.add('startListening:${locale ?? ''}');
    return {'ok': true, 'text': 'status', 'locale': locale ?? 'en-IN'};
  }

  @override
  Future<void> cancelListening() async {
    calls.add('cancelListening');
  }

  @override
  Future<Map<String, dynamic>> speak(String text, {String? locale}) async {
    calls.add('speak:$text');
    return {'ok': true};
  }

  @override
  Future<void> stopSpeaking() async {
    calls.add('stopSpeaking');
  }

  @override
  Future<ScreenVisionStatus> getScreenVisionStatus() async => visionStatus;

  @override
  Future<ScreenVisionStatus> requestScreenVisionConsent() async {
    visionStatus = const ScreenVisionStatus(active: true, width: 720, height: 1600, detail: 'Active (720x1600)');
    return visionStatus;
  }

  @override
  Future<ScreenVisionStatus> stopScreenVision() async {
    visionStatus = const ScreenVisionStatus(active: false, detail: 'Off');
    return visionStatus;
  }

  @override
  Future<ScreenVisionStatus> setScreenVisionPaused(bool paused) async {
    visionStatus = ScreenVisionStatus(active: visionStatus.active, paused: paused);
    return visionStatus;
  }

  bool deviceLocked = false;

  @override
  Future<bool> isDeviceLocked() async => deviceLocked;

  @override
  Future<void> setAutomationPaused(bool paused) async {}

  @override
  Future<Map<String, dynamic>> inspectScreen() async => {
        'ok': true,
        'active_package': 'com.example.app',
        'elements': [],
      };

  @override
  Future<Map<String, dynamic>> clickText(String text, {bool longClick = false}) async =>
      {'ok': true, 'verified': true, 'ui_changed': true, 'matched_label': text};

  @override
  Future<Map<String, dynamic>> typeText(String target, String text) async =>
      {'ok': true, 'verified': true, 'typed': text};

  @override
  Future<Map<String, dynamic>> scroll(String direction) async =>
      {'ok': true, 'verified': true, 'ui_changed': true};

  @override
  Future<Map<String, dynamic>> tapXy(double x, double y) async =>
      {'ok': true, 'verified': true, 'ui_changed': true};

  @override
  Future<Map<String, dynamic>> navigateGlobal(String action) async =>
      {'ok': true, 'action': action};

  @override
  Future<Map<String, bool>> discoverInstalledApps() async => {
        'canva': canvaInstalled,
        'capcut': capCutInstalled,
        'whatsapp': true,
        'muse_app': museInstalled,
      };

  @override
  Future<Map<String, dynamic>> detectMuse() async => {
        'ok': true,
        'native_app_installed': museInstalled,
        'whatsapp_channel_available': true,
        'web_url': 'https://muse.ai',
      };

  @override
  Future<Map<String, dynamic>> launchMuseWorkflow({String? prompt}) async {
    calls.add('muse:${prompt ?? ''}');
    return {
      'ok': true,
      'status': museInstalled ? 'OPENED_MUSE_APP' : 'OPENED_MUSE_WEB',
      'reason': museInstalled ? 'Opened Muse app.' : 'Opened muse.ai in browser.',
    };
  }

  @override
  Future<Map<String, dynamic>> openApp(String name) async {
    calls.add('openApp:$name');
    return {
      'ok': true,
      'status': 'LAUNCHED_AWAITING_ACTION',
      'reason': 'Opened $name.',
    };
  }

  @override
  Future<Map<String, dynamic>> searchWeb(String query) async {
    calls.add('search:$query');
    return {'ok': true, 'status': 'SEARCH_OPENED', 'reason': 'Opened search for "$query".'};
  }

  @override
  Future<Map<String, dynamic>> openHttpsUrl(String url) async {
    calls.add('openUrl:$url');
    return {'ok': true, 'status': 'URL_OPENED', 'url': url, 'reason': 'Opened $url in browser.'};
  }

  @override
  Future<Map<String, dynamic>> playMedia(String query) async {
    calls.add('play:$query');
    return {'ok': true, 'status': 'MEDIA_SEARCH_OPENED', 'reason': 'Opened YouTube search for "$query".'};
  }

  @override
  Future<Map<String, dynamic>> getLatestProduct() async => {
        'ok': true,
        'title': 'Cotton Kurta',
        'local_image_filename': 'product_123.jpg',
      };

  @override
  Future<Map<String, dynamic>> resolveContacts(String query) async {
    calls.add('resolveContacts:$query');
    return contactsResult;
  }

  @override
  Future<Map<String, dynamic>> executeWhatsAppMessage({
    required String contactName,
    required String phoneNumber,
    required String body,
    required bool autoSendAuthorized,
  }) async {
    calls.add('whatsapp:$contactName:$autoSendAuthorized');
    return {
      'ok': whatsappSentVerified,
      'status': whatsappSentVerified ? 'VERIFIED_SENT' : 'DRAFT_READY_IN_WHATSAPP',
      'delivery_state': whatsappSentVerified ? 'SENT_VERIFIED' : 'DRAFTED',
      'verified_sent': whatsappSentVerified,
      'reason': whatsappSentVerified
          ? 'Verified WhatsApp message sent to "$contactName".'
          : 'Draft ready in WhatsApp for "$contactName".',
    };
  }

  @override
  Future<Map<String, dynamic>> openSmsDraft({
    required String phoneNumber,
    required String contactName,
    required String body,
  }) async {
    calls.add('sms:$contactName:$phoneNumber');
    return {
      'ok': true,
      'status': 'SMS_DRAFT_OPENED',
      'delivery_state': 'HANDED_OFF',
      'verified_sent': false,
      'reason': 'Opened SMS draft to "$contactName" ($phoneNumber). Tap Send in Messages to confirm.',
    };
  }

  @override
  Future<Map<String, dynamic>> launchCanvaWorkflow({
    required String brief,
    String? productImageName,
  }) async {
    calls.add('canva:$brief');
    if (!canvaInstalled) {
      return {
        'ok': false,
        'status': 'APP_NOT_INSTALLED',
        'reason': 'Canva is not installed — JARVIS X will not substitute an internal generator.',
      };
    }
    return {
      'ok': true,
      'status': 'OPENED_EXTERNAL_AWAITING_EXPORT',
      'started_at_ms': 1700000000000,
      'reason': 'Opened Canva with your brief copied to clipboard.',
    };
  }

  @override
  Future<Map<String, dynamic>> launchGoogleFlowWorkflow({
    required String prompt,
    String? url,
  }) async {
    calls.add('google_flow:$prompt');
    return {
      'ok': true,
      'status': 'OPENED_EXTERNAL_AWAITING_EXPORT',
      'started_at_ms': 1700000001000,
      'reason': 'Opened Google Flow in Chrome with your prompt copied to clipboard.',
    };
  }

  @override
  Future<Map<String, dynamic>> launchCapCutWorkflow({
    required String brief,
    String? videoFilename,
    List<String> extraMediaFilenames = const [],
  }) async {
    calls.add('capcut:$brief');
    if (!capCutInstalled) {
      return {
        'ok': false,
        'status': 'APP_NOT_INSTALLED',
        'reason': 'CapCut is not installed — JARVIS X will not substitute an internal generator.',
      };
    }
    return {
      'ok': true,
      'status': 'OPENED_EXTERNAL_AWAITING_EXPORT',
      'started_at_ms': 1700000002000,
      'media_count': (videoFilename != null ? 1 : 0) + extraMediaFilenames.length,
      'reason': 'Opened CapCut with your editing brief on clipboard.',
    };
  }

  List<Map<String, dynamic>> workspaceAssets = [];

  @override
  Future<Map<String, dynamic>> launchSocialPostWorkflow({
    required String platform,
    required String caption,
    String? mediaFilename,
  }) async {
    calls.add('social:$platform:${mediaFilename ?? ''}');
    return {
      'ok': true,
      'status': 'OPENED_PLATFORM_AWAITING_PUBLISH',
      'platform': platform,
      'verified_published': false,
      'reason': 'Opened $platform with caption on clipboard (awaiting manual Post).',
    };
  }

  @override
  Future<List<Map<String, dynamic>>> listWorkspaceAssets() async =>
      List<Map<String, dynamic>>.from(workspaceAssets);

  @override
  Future<bool> deleteWorkspaceAsset(String filename) async {
    final before = workspaceAssets.length;
    workspaceAssets.removeWhere((a) => a['name'] == filename);
    return workspaceAssets.length < before;
  }

  @override
  Future<Map<String, dynamic>> pickWorkspaceMedia() async {
    final added = {
      'name': 'user_image_test.jpg',
      'kind': 'image',
      'size_bytes': 24576,
      'source': 'user_upload',
    };
    workspaceAssets.insert(0, added);
    return {'ok': true, ...added, 'reason': 'Added user_image_test.jpg.'};
  }

  @override
  Future<Map<String, dynamic>> scanRecentExports(int sinceEpochMs) async {
    if (scanExportsOverride != null) {
      return Map<String, dynamic>.from(scanExportsOverride!);
    }
    return {
      'ok': true,
      'count': lastExportCount,
      'reason': lastExportCount > 0
          ? 'Verified $lastExportCount newly exported media file(s).'
          : 'No newly exported media file detected since workflow started.',
    };
  }

  @override
  Future<Map<String, dynamic>> fetchProductFromUrl(String url) async => {
        'ok': true,
        'url': url,
        'title': 'Cotton Kurta',
        'price': '1299',
        'currency': 'INR',
        'local_image_filename': 'product_123.jpg',
      };

  @override
  Future<AiConfigStatus> getAiConfig() async => aiConfig;

  @override
  Future<void> setGeminiModel(String model) async {
    aiConfig = AiConfigStatus(
      configured: aiConfig.configured,
      mode: aiConfig.mode,
      model: model,
    );
  }

  @override
  Future<Map<String, dynamic>> aiGenerateWithTools({
    required String model,
    required String systemInstruction,
    required String contentsJson,
    required String toolsJson,
    required bool attachScreenFrame,
  }) async {
    lastAttachScreenFrame = attachScreenFrame;
    final handler = aiHandler;
    if (handler != null) return handler(model, contentsJson);
    return {
      'ok': true,
      'raw_json':
          '{"candidates":[{"content":{"parts":[{"text":"Ready."}]}}]}',
    };
  }

  @override
  Future<String> ensureConversation() async => 'conv_main';

  @override
  Future<List<ChatMessage>> listMessages(String conversationId, {int limit = 80}) async =>
      List.of(storedMessages);

  @override
  Future<String> insertMessage(String conversationId, String role, String content) async {
    final id = 'm_${storedMessages.length + 1}';
    storedMessages.add(
      ChatMessage(
        id: id,
        role: role,
        content: content,
        createdAt: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    return id;
  }

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> putSetting(String key, String value) async {
    settings[key] = value;
  }

  final Map<String, Map<String, dynamic>> storedMemories = {};
  final List<Map<String, dynamic>> storedAutomations = [];

  @override
  Future<String> saveMemory(String keyName, String content, {String memoryType = 'general'}) async {
    final id = 'mem_${keyName.toLowerCase()}';
    storedMemories[keyName.toLowerCase()] = {
      'id': id,
      'key_name': keyName,
      'content': content,
      'memory_type': memoryType,
    };
    return id;
  }

  @override
  Future<List<Map<String, dynamic>>> searchMemories(String query, {int limit = 20}) async {
    final q = query.toLowerCase();
    return storedMemories.values
        .where((m) =>
            q.isEmpty ||
            m['key_name'].toString().toLowerCase().contains(q) ||
            m['content'].toString().toLowerCase().contains(q))
        .take(limit)
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  @override
  Future<bool> deleteMemory(String id) async {
    final before = storedMemories.length;
    storedMemories.removeWhere((_, v) => v['id'] == id);
    return storedMemories.length < before;
  }

  @override
  Future<String> upsertAutomation({
    required String id,
    required String name,
    required String triggerType,
    required String command,
    bool isActive = true,
  }) async {
    storedAutomations.removeWhere((a) => a['id'] == id);
    storedAutomations.insert(0, {
      'id': id,
      'name': name,
      'trigger_type': triggerType,
      'command': command,
      'is_active': isActive,
      'run_count': 0,
    });
    return id;
  }

  @override
  Future<List<Map<String, dynamic>>> listAutomations({int limit = 30}) async =>
      storedAutomations.take(limit).map((m) => Map<String, dynamic>.from(m)).toList();

  @override
  Future<bool> deleteAutomation(String id) async {
    final before = storedAutomations.length;
    storedAutomations.removeWhere((a) => a['id'] == id);
    return storedAutomations.length < before;
  }

  @override
  Future<void> recordAutomationRun(String id) async {
    calls.add('recordAutomationRun:$id');
    for (final a in storedAutomations) {
      if (a['id'] == id) {
        a['run_count'] = ((a['run_count'] as int?) ?? 0) + 1;
      }
    }
  }

  @override
  Future<String> upsertTask(AssistantTask task) async {
    storedTasks.removeWhere((t) => t.id == task.id);
    storedTasks.add(task);
    return task.id;
  }

  @override
  Future<List<AssistantTask>> listTasks({int limit = 50}) async => List.of(storedTasks);

  @override
  Future<List<Map<String, dynamic>>> listNotifications({int limit = 30}) async => [];

  @override
  Future<Map<String, dynamic>> launchAdobeExpressWorkflow({
    required String brief,
    String? productImageName,
  }) async {
    calls.add('adobe_express:$brief');
    if (!adobeExpressInstalled) {
      return {
        'ok': false,
        'status': 'APP_NOT_INSTALLED',
        'reason': 'Adobe Express is not installed — JARVIS X will not substitute an internal generator.',
      };
    }
    return {
      'ok': true,
      'status': 'OPENED_EXTERNAL_AWAITING_EXPORT',
      'started_at_ms': 1700000003000,
      'reason': 'Opened Adobe Express with your brief copied to clipboard.',
    };
  }

  @override
  Future<Map<String, dynamic>> dialContact({
    required String phoneNumber,
    String? displayName,
  }) async {
    calls.add('dial:$phoneNumber');
    return {
      'ok': true,
      'status': 'DIALER_OPENED',
      'reason': 'Opened dialer for ${displayName ?? phoneNumber}.',
    };
  }

  @override
  Future<Map<String, dynamic>> controlMedia(String action) async {
    calls.add('media:$action');
    return {'ok': true, 'status': 'MEDIA_CONTROL_SENT', 'reason': 'Sent media action "$action".'};
  }

  @override
  Future<Map<String, dynamic>> auditFourthwallStorefront(String url) async {
    calls.add('audit:$url');
    return Map<String, dynamic>.from(storefrontAuditResult);
  }

  @override
  Future<List<Map<String, dynamic>>> discoverAiApps() async =>
      storedAiApps.map((m) => Map<String, dynamic>.from(m)).toList();

  @override
  Future<Map<String, dynamic>> detectScreenDialogs() async => {
        'ok': true,
        'active_package': 'com.example.app',
        'is_dialog': false,
        'dialogs': <String>[],
        'errors': <String>[],
      };

  @override
  Future<void> cancelPhoneAiSession() async {
    calls.add('cancelPhoneAiSession');
  }

  @override
  Future<Map<String, dynamic>> sendPromptToPhoneAiApp({
    required String appKey,
    required String prompt,
    int timeoutMs = 28000,
    bool allowWebFallback = true,
  }) async {
    calls.add('phoneAi:$appKey:$allowWebFallback');
    final handler = phoneAiHandler;
    if (handler != null) return handler(appKey, prompt);
    return Map<String, dynamic>.from(phoneAiResult);
  }

  String pcUrl = '';
  bool pcHasToken = false;
  Map<String, dynamic> pcCommandResult = {
    'ok': true,
    'os': 'Windows',
    'disk_free_gb': 120.5,
  };

  @override
  Future<Map<String, dynamic>> getPcConfig() async => {
        'url': pcUrl,
        'has_token': pcHasToken,
      };

  @override
  Future<Map<String, dynamic>> savePcConfig({required String url, String? token}) async {
    pcUrl = url;
    if (token != null) pcHasToken = token.trim().isNotEmpty;
    return {'ok': true, 'url': pcUrl, 'has_token': pcHasToken};
  }

  Map<String, dynamic> Function(String action, Map<String, dynamic> args)? pcCommandHandler;

  @override
  Future<Map<String, dynamic>> pcCommand({
    required String action,
    Map<String, dynamic> args = const {},
    String? urlOverride,
  }) async {
    calls.add('pc:$action');
    final handler = pcCommandHandler;
    if (handler != null) return handler(action, args);
    return Map<String, dynamic>.from(pcCommandResult);
  }

  @override
  Future<List<Map<String, dynamic>>> listAppCapabilities() async =>
      storedAiApps.map((m) => Map<String, dynamic>.from(m)).toList();

  @override
  Future<String> upsertOvernightQueue({
    required String id,
    required String title,
    required String objective,
    required String status,
    required String checkpointJson,
  }) async {
    storedOvernightQueues.removeWhere((q) => q['id'] == id);
    storedOvernightQueues.insert(0, {
      'id': id,
      'title': title,
      'objective': objective,
      'status': status,
      'checkpoint_json': checkpointJson,
    });
    return id;
  }

  @override
  Future<List<Map<String, dynamic>>> listOvernightQueues({int limit = 30}) async =>
      storedOvernightQueues.take(limit).map((m) => Map<String, dynamic>.from(m)).toList();

  @override
  Future<String> upsertProjectContext({
    required String id,
    required String title,
    required String summary,
    required String designNotes,
    required String lastDecision,
    String status = 'ACTIVE',
  }) async {
    storedProjectContexts.removeWhere((p) => p['id'] == id);
    storedProjectContexts.insert(0, {
      'id': id,
      'title': title,
      'summary': summary,
      'design_notes': designNotes,
      'last_decision': lastDecision,
      'status': status,
    });
    return id;
  }

  @override
  Future<List<Map<String, dynamic>>> listProjectContexts() async =>
      storedProjectContexts.map((m) => Map<String, dynamic>.from(m)).toList();

  @override
  Future<String> upsertWebsiteMonitor({
    required String id,
    required String label,
    required String url,
  }) async {
    storedWebsiteMonitors.removeWhere((m) => m['id'] == id);
    storedWebsiteMonitors.insert(0, {
      'id': id,
      'label': label,
      'url': url,
    });
    return id;
  }

  @override
  Future<List<Map<String, dynamic>>> listWebsiteMonitors() async =>
      storedWebsiteMonitors.map((m) => Map<String, dynamic>.from(m)).toList();

  @override
  Future<void> upsertApproval({
    required String id,
    String? taskId,
    required String title,
    required String reason,
    required String status,
  }) async {
    storedApprovals.removeWhere((a) => a['id'] == id);
    storedApprovals.add({
      'id': id,
      'task_id': taskId,
      'title': title,
      'reason': reason,
      'status': status,
    });
    if (status == 'APPROVED' || status == 'CANCELLED') {
      storedResolvedApprovalIds.add(id);
    }
  }

  @override
  Future<List<String>> listResolvedApprovalIds() async => storedResolvedApprovalIds.toList();

  @override
  Future<void> insertAuditLog(String action, String actor, String detail) async {
    auditActions.add('$action:$detail');
  }

  @override
  Future<Map<String, dynamic>> dbStats() async => {'engine': 'fake'};

  void dispose() {
    eventController.close();
  }
}
