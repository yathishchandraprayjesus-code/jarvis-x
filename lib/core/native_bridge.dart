import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'models.dart';

/// Injectable interface separating business logic & tests from Android channels.
abstract class JarvisBridge {
  Stream<Map<String, dynamic>> get events;

  Future<List<PermissionItem>> getPermissionsSnapshot();
  Future<List<PermissionItem>> requestPermission(String key);
  Future<void> dismissPermissionForSession(String key);
  Future<void> openPermissionSettings(String key);

  Future<VoiceStatus> getVoiceStatus();
  Future<VoiceStatus> configureVoice({String? locale, double? rate});
  Future<Map<String, dynamic>> startListening({String? locale});
  Future<void> cancelListening();
  Future<Map<String, dynamic>> speak(String text, {String? locale});
  Future<void> stopSpeaking();

  Future<ScreenVisionStatus> getScreenVisionStatus();
  Future<ScreenVisionStatus> requestScreenVisionConsent();
  Future<ScreenVisionStatus> stopScreenVision();
  Future<ScreenVisionStatus> setScreenVisionPaused(bool paused);

  Future<bool> isDeviceLocked();
  Future<void> setAutomationPaused(bool paused);
  Future<Map<String, dynamic>> inspectScreen();
  Future<Map<String, dynamic>> detectScreenDialogs();
  Future<Map<String, dynamic>> clickText(String text, {bool longClick = false});
  Future<Map<String, dynamic>> typeText(String target, String text);
  Future<Map<String, dynamic>> scroll(String direction);
  Future<Map<String, dynamic>> tapXy(double x, double y);
  Future<Map<String, dynamic>> navigateGlobal(String action);

  Future<Map<String, bool>> discoverInstalledApps();
  Future<Map<String, dynamic>> detectMuse();
  Future<Map<String, dynamic>> launchMuseWorkflow({String? prompt});
  Future<Map<String, dynamic>> openApp(String name);
  Future<Map<String, dynamic>> searchWeb(String query);
  Future<Map<String, dynamic>> openHttpsUrl(String url);
  Future<Map<String, dynamic>> playMedia(String query);
  Future<Map<String, dynamic>> getLatestProduct();
  Future<Map<String, dynamic>> resolveContacts(String query);
  Future<Map<String, dynamic>> executeWhatsAppMessage({
    required String contactName,
    required String phoneNumber,
    required String body,
    required bool autoSendAuthorized,
  });
  Future<Map<String, dynamic>> openSmsDraft({
    required String phoneNumber,
    required String contactName,
    required String body,
  });
  Future<Map<String, dynamic>> launchCanvaWorkflow({
    required String brief,
    String? productImageName,
  });
  Future<Map<String, dynamic>> launchGoogleFlowWorkflow({
    required String prompt,
    String? url,
  });
  Future<Map<String, dynamic>> launchCapCutWorkflow({
    required String brief,
    String? videoFilename,
    List<String> extraMediaFilenames = const [],
  });
  Future<Map<String, dynamic>> launchAdobeExpressWorkflow({
    required String brief,
    String? productImageName,
  });
  Future<Map<String, dynamic>> launchSocialPostWorkflow({
    required String platform,
    required String caption,
    String? mediaFilename,
  });
  Future<List<Map<String, dynamic>>> listWorkspaceAssets();
  Future<bool> deleteWorkspaceAsset(String filename);
  Future<Map<String, dynamic>> pickWorkspaceMedia();
  Future<Map<String, dynamic>> dialContact({
    required String phoneNumber,
    String? displayName,
  });
  Future<Map<String, dynamic>> controlMedia(String action);
  Future<Map<String, dynamic>> auditFourthwallStorefront(String url);
  Future<List<Map<String, dynamic>>> discoverAiApps();
  Future<void> cancelPhoneAiSession();
  Future<Map<String, dynamic>> sendPromptToPhoneAiApp({
    required String appKey,
    required String prompt,
    int timeoutMs = 28000,
    bool allowWebFallback = true,
  });
  Future<Map<String, dynamic>> scanRecentExports(int sinceEpochMs);
  Future<Map<String, dynamic>> fetchProductFromUrl(String url);
  Future<Map<String, dynamic>> getPcConfig();
  Future<Map<String, dynamic>> savePcConfig({required String url, String? token});
  Future<Map<String, dynamic>> pcCommand({
    required String action,
    Map<String, dynamic> args = const {},
    String? urlOverride,
  });

  Future<AiConfigStatus> getAiConfig();
  Future<void> setGeminiModel(String model);
  Future<Map<String, dynamic>> aiGenerateWithTools({
    required String model,
    required String systemInstruction,
    required String contentsJson,
    required String toolsJson,
    required bool attachScreenFrame,
  });

  Future<String> ensureConversation();
  Future<List<ChatMessage>> listMessages(String conversationId, {int limit = 80});
  Future<String> insertMessage(String conversationId, String role, String content);
  Future<String?> getSetting(String key);
  Future<void> putSetting(String key, String value);
  Future<String> saveMemory(String keyName, String content, {String memoryType = 'general'});
  Future<List<Map<String, dynamic>>> searchMemories(String query, {int limit = 20});
  Future<bool> deleteMemory(String id);
  Future<String> upsertTask(AssistantTask task);
  Future<List<AssistantTask>> listTasks({int limit = 50});
  Future<List<Map<String, dynamic>>> listNotifications({int limit = 30});
  Future<List<Map<String, dynamic>>> listAppCapabilities();
  Future<String> upsertOvernightQueue({
    required String id,
    required String title,
    required String objective,
    required String status,
    required String checkpointJson,
  });
  Future<List<Map<String, dynamic>>> listOvernightQueues({int limit = 30});
  Future<String> upsertProjectContext({
    required String id,
    required String title,
    required String summary,
    required String designNotes,
    required String lastDecision,
    String status = 'ACTIVE',
  });
  Future<List<Map<String, dynamic>>> listProjectContexts();
  Future<String> upsertWebsiteMonitor({
    required String id,
    required String label,
    required String url,
  });
  Future<List<Map<String, dynamic>>> listWebsiteMonitors();
  Future<void> upsertApproval({
    required String id,
    String? taskId,
    required String title,
    required String reason,
    required String status,
  });
  Future<List<String>> listResolvedApprovalIds();
  Future<String> upsertAutomation({
    required String id,
    required String name,
    required String triggerType,
    required String command,
    bool isActive = true,
  });
  Future<List<Map<String, dynamic>>> listAutomations({int limit = 30});
  Future<bool> deleteAutomation(String id);
  Future<void> recordAutomationRun(String id);
  Future<void> insertAuditLog(String action, String actor, String detail);
  Future<Map<String, dynamic>> dbStats();
}

class MethodChannelJarvisBridge implements JarvisBridge {
  MethodChannelJarvisBridge();

  static const MethodChannel _channel = MethodChannel('jarvis_x/phone_control');
  static const EventChannel _eventChannel = EventChannel('jarvis_x/events');

  Stream<Map<String, dynamic>>? _cachedEvents;

  @override
  Stream<Map<String, dynamic>> get events {
    _cachedEvents ??= _eventChannel
        .receiveBroadcastStream()
        .where((e) => e is Map)
        .map((e) => _stringKeyMap(e as Map));
    return _cachedEvents!;
  }

  Map<String, dynamic> _stringKeyMap(Map<Object?, Object?> raw) {
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }

  Future<Map<String, dynamic>> _invokeMap(String method, [Map<String, dynamic>? args]) async {
    final res = await _channel.invokeMethod<dynamic>(method, args);
    if (res is Map) return _stringKeyMap(res);
    return {'ok': false, 'reason': 'Unexpected response from native layer.'};
  }

  @override
  Future<List<PermissionItem>> getPermissionsSnapshot() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('getPermissionsSnapshot') ?? [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(PermissionItem.fromMap)
        .toList();
  }

  @override
  Future<List<PermissionItem>> requestPermission(String key) async {
    final raw = await _channel.invokeMethod<List<dynamic>>('requestPermission', {'key': key}) ?? [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(PermissionItem.fromMap)
        .toList();
  }

  @override
  Future<void> dismissPermissionForSession(String key) async {
    await _channel.invokeMethod<void>('dismissPermissionForSession', {'key': key});
  }

  @override
  Future<void> openPermissionSettings(String key) async {
    await _channel.invokeMethod<void>('openPermissionSettings', {'key': key});
  }

  @override
  Future<VoiceStatus> getVoiceStatus() async {
    return VoiceStatus.fromMap(await _invokeMap('getVoiceStatus'));
  }

  @override
  Future<VoiceStatus> configureVoice({String? locale, double? rate}) async {
    return VoiceStatus.fromMap(
      await _invokeMap('configureVoice', {
        'locale': ?locale,
        'rate': ?rate,
      }),
    );
  }

  @override
  Future<Map<String, dynamic>> startListening({String? locale}) {
    return _invokeMap('startListening', {'locale': ?locale});
  }

  @override
  Future<void> cancelListening() async {
    await _channel.invokeMethod<void>('cancelListening');
  }

  @override
  Future<Map<String, dynamic>> speak(String text, {String? locale}) {
    return _invokeMap('speak', {'text': text, 'locale': ?locale});
  }

  @override
  Future<void> stopSpeaking() async {
    await _channel.invokeMethod<void>('stopSpeaking');
  }

  @override
  Future<ScreenVisionStatus> getScreenVisionStatus() async {
    return ScreenVisionStatus.fromMap(await _invokeMap('getScreenVisionStatus'));
  }

  @override
  Future<ScreenVisionStatus> requestScreenVisionConsent() async {
    return ScreenVisionStatus.fromMap(await _invokeMap('requestScreenVisionConsent'));
  }

  @override
  Future<ScreenVisionStatus> stopScreenVision() async {
    return ScreenVisionStatus.fromMap(await _invokeMap('stopScreenVision'));
  }

  @override
  Future<ScreenVisionStatus> setScreenVisionPaused(bool paused) async {
    return ScreenVisionStatus.fromMap(
      await _invokeMap('setScreenVisionPaused', {'paused': paused}),
    );
  }

  @override
  Future<bool> isDeviceLocked() async {
    return (await _channel.invokeMethod<bool>('isDeviceLocked')) ?? false;
  }

  @override
  Future<void> setAutomationPaused(bool paused) async {
    await _channel.invokeMethod<void>('setAutomationPaused', {'paused': paused});
  }

  @override
  Future<Map<String, dynamic>> inspectScreen() => _invokeMap('inspectScreen');

  @override
  Future<Map<String, dynamic>> detectScreenDialogs() => _invokeMap('detectScreenDialogs');

  @override
  Future<Map<String, dynamic>> clickText(String text, {bool longClick = false}) =>
      _invokeMap('accessibilityClickText', {'text': text, 'longClick': longClick});

  @override
  Future<Map<String, dynamic>> typeText(String target, String text) =>
      _invokeMap('accessibilityTypeText', {'target': target, 'text': text});

  @override
  Future<Map<String, dynamic>> scroll(String direction) =>
      _invokeMap('accessibilityScroll', {'direction': direction});

  @override
  Future<Map<String, dynamic>> tapXy(double x, double y) =>
      _invokeMap('accessibilityTapXy', {'x': x, 'y': y});

  @override
  Future<Map<String, dynamic>> navigateGlobal(String action) =>
      _invokeMap('accessibilityNavigate', {'action': action});

  @override
  Future<Map<String, bool>> discoverInstalledApps() async {
    final map = await _invokeMap('discoverInstalledApps');
    return map.map((k, v) => MapEntry(k, v == true));
  }

  @override
  Future<Map<String, dynamic>> detectMuse() => _invokeMap('detectMuse');

  @override
  Future<Map<String, dynamic>> launchMuseWorkflow({String? prompt}) =>
      _invokeMap('launchMuseWorkflow', {'prompt': ?prompt});

  @override
  Future<Map<String, dynamic>> openApp(String name) => _invokeMap('openApp', {'name': name});

  @override
  Future<Map<String, dynamic>> searchWeb(String query) =>
      _invokeMap('searchWeb', {'query': query});

  @override
  Future<Map<String, dynamic>> openHttpsUrl(String url) =>
      _invokeMap('openHttpsUrl', {'url': url});

  @override
  Future<Map<String, dynamic>> playMedia(String query) =>
      _invokeMap('playMedia', {'query': query});

  @override
  Future<Map<String, dynamic>> getLatestProduct() => _invokeMap('getLatestProduct');

  @override
  Future<Map<String, dynamic>> resolveContacts(String query) =>
      _invokeMap('resolveContacts', {'query': query});

  @override
  Future<Map<String, dynamic>> executeWhatsAppMessage({
    required String contactName,
    required String phoneNumber,
    required String body,
    required bool autoSendAuthorized,
  }) {
    return _invokeMap('executeWhatsAppMessage', {
      'contactName': contactName,
      'phoneNumber': phoneNumber,
      'body': body,
      'autoSendAuthorized': autoSendAuthorized,
    });
  }

  @override
  Future<Map<String, dynamic>> openSmsDraft({
    required String phoneNumber,
    required String contactName,
    required String body,
  }) {
    return _invokeMap('openSmsDraft', {
      'phoneNumber': phoneNumber,
      'contactName': contactName,
      'body': body,
    });
  }

  @override
  Future<Map<String, dynamic>> launchCanvaWorkflow({
    required String brief,
    String? productImageName,
  }) {
    return _invokeMap('launchCanvaWorkflow', {
      'brief': brief,
      'productImageName': ?productImageName,
    });
  }

  @override
  Future<Map<String, dynamic>> launchGoogleFlowWorkflow({
    required String prompt,
    String? url,
  }) {
    return _invokeMap('launchGoogleFlowWorkflow', {
      'prompt': prompt,
      'url': ?url,
    });
  }

  @override
  Future<Map<String, dynamic>> launchCapCutWorkflow({
    required String brief,
    String? videoFilename,
    List<String> extraMediaFilenames = const [],
  }) {
    return _invokeMap('launchCapCutWorkflow', {
      'brief': brief,
      'videoFilename': ?videoFilename,
      if (extraMediaFilenames.isNotEmpty)
        'extraMediaFilenames': extraMediaFilenames,
    });
  }

  @override
  Future<Map<String, dynamic>> launchAdobeExpressWorkflow({
    required String brief,
    String? productImageName,
  }) {
    return _invokeMap('launchAdobeExpressWorkflow', {
      'brief': brief,
      'productImageName': ?productImageName,
    });
  }

  @override
  Future<Map<String, dynamic>> launchSocialPostWorkflow({
    required String platform,
    required String caption,
    String? mediaFilename,
  }) {
    return _invokeMap('launchSocialPostWorkflow', {
      'platform': platform,
      'caption': caption,
      'mediaFilename': ?mediaFilename,
    });
  }

  @override
  Future<List<Map<String, dynamic>>> listWorkspaceAssets() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('listWorkspaceAssets') ?? [];
    return raw.whereType<Map<Object?, Object?>>().map(_stringKeyMap).toList();
  }

  @override
  Future<bool> deleteWorkspaceAsset(String filename) async {
    return await _channel.invokeMethod<bool>('deleteWorkspaceAsset', {'filename': filename}) ?? false;
  }

  @override
  Future<Map<String, dynamic>> pickWorkspaceMedia() => _invokeMap('pickWorkspaceMedia');

  @override
  Future<Map<String, dynamic>> dialContact({
    required String phoneNumber,
    String? displayName,
  }) {
    return _invokeMap('dialContact', {
      'phoneNumber': phoneNumber,
      'displayName': ?displayName,
    });
  }

  @override
  Future<Map<String, dynamic>> controlMedia(String action) =>
      _invokeMap('controlMedia', {'action': action});

  @override
  Future<Map<String, dynamic>> auditFourthwallStorefront(String url) =>
      _invokeMap('auditFourthwallStorefront', {'url': url});

  @override
  Future<List<Map<String, dynamic>>> discoverAiApps() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('discoverAiApps') ?? [];
    return raw.whereType<Map<Object?, Object?>>().map(_stringKeyMap).toList();
  }

  @override
  Future<void> cancelPhoneAiSession() async {
    await _channel.invokeMethod<void>('cancelPhoneAiSession');
  }

  @override
  Future<Map<String, dynamic>> sendPromptToPhoneAiApp({
    required String appKey,
    required String prompt,
    int timeoutMs = 28000,
    bool allowWebFallback = true,
  }) {
    return _invokeMap('sendPromptToPhoneAiApp', {
      'appKey': appKey,
      'prompt': prompt,
      'timeoutMs': timeoutMs,
      'allowWebFallback': allowWebFallback,
    });
  }

  @override
  Future<Map<String, dynamic>> scanRecentExports(int sinceEpochMs) =>
      _invokeMap('scanRecentExports', {'sinceEpochMs': sinceEpochMs});

  @override
  Future<Map<String, dynamic>> fetchProductFromUrl(String url) =>
      _invokeMap('fetchProductFromUrl', {'url': url});

  @override
  Future<Map<String, dynamic>> getPcConfig() => _invokeMap('getPcConfig');

  @override
  Future<Map<String, dynamic>> savePcConfig({required String url, String? token}) =>
      _invokeMap('savePcConfig', {
        'url': url,
        'token': ?token,
      });

  @override
  Future<Map<String, dynamic>> pcCommand({
    required String action,
    Map<String, dynamic> args = const {},
    String? urlOverride,
  }) =>
      _invokeMap('pcCommand', {
        'action': action,
        'argsJson': jsonEncode(args),
        'url': ?urlOverride,
      });

  @override
  Future<AiConfigStatus> getAiConfig() async {
    final map = await _invokeMap('getAiConfig');
    return AiConfigStatus(
      configured: map['configured'] == true,
      mode: map['mode']?.toString() ?? 'unconfigured',
      model: map['model']?.toString() ?? 'gemini-3.5-flash-lite',
    );
  }

  @override
  Future<void> setGeminiModel(String model) async {
    await _channel.invokeMethod<void>('setGeminiModel', {'model': model});
  }

  @override
  Future<Map<String, dynamic>> aiGenerateWithTools({
    required String model,
    required String systemInstruction,
    required String contentsJson,
    required String toolsJson,
    required bool attachScreenFrame,
  }) {
    return _invokeMap('aiGenerateWithTools', {
      'model': model,
      'systemInstruction': systemInstruction,
      'contentsJson': contentsJson,
      'toolsJson': toolsJson,
      'attachScreenFrame': attachScreenFrame,
    });
  }

  @override
  Future<String> ensureConversation() async {
    return await _channel.invokeMethod<String>('ensureConversation') ?? 'conv_main';
  }

  @override
  Future<List<ChatMessage>> listMessages(String conversationId, {int limit = 80}) async {
    final raw = await _channel.invokeMethod<List<dynamic>>(
          'listMessages',
          {'conversationId': conversationId, 'limit': limit},
        ) ??
        [];
    return raw.whereType<Map<Object?, Object?>>().map((m) {
      return ChatMessage(
        id: m['id']?.toString() ?? '',
        role: m['role']?.toString() ?? 'user',
        content: m['content']?.toString() ?? '',
        createdAt: m['created_at']?.toString() ?? '',
      );
    }).toList();
  }

  @override
  Future<String> insertMessage(String conversationId, String role, String content) async {
    return await _channel.invokeMethod<String>(
          'insertMessage',
          {'conversationId': conversationId, 'role': role, 'content': content},
        ) ??
        '';
  }

  @override
  Future<String?> getSetting(String key) =>
      _channel.invokeMethod<String>('getSetting', {'key': key});

  @override
  Future<void> putSetting(String key, String value) async {
    await _channel.invokeMethod<void>('putSetting', {'key': key, 'value': value});
  }

  @override
  Future<String> saveMemory(String keyName, String content, {String memoryType = 'general'}) async {
    return await _channel.invokeMethod<String>(
          'saveMemory',
          {'keyName': keyName, 'content': content, 'memoryType': memoryType},
        ) ??
        '';
  }

  @override
  Future<List<Map<String, dynamic>>> searchMemories(String query, {int limit = 20}) async {
    final raw = await _channel.invokeMethod<List<dynamic>>(
          'searchMemories',
          {'query': query, 'limit': limit},
        ) ??
        [];
    return raw.whereType<Map<Object?, Object?>>().map(_stringKeyMap).toList();
  }

  @override
  Future<bool> deleteMemory(String id) async {
    return await _channel.invokeMethod<bool>('deleteMemory', {'id': id}) ?? false;
  }

  @override
  Future<String> upsertTask(AssistantTask task) async {
    return await _channel.invokeMethod<String>('upsertTask', task.toDbMap()) ?? task.id;
  }

  @override
  Future<List<AssistantTask>> listTasks({int limit = 50}) async {
    final raw = await _channel.invokeMethod<List<dynamic>>('listTasks', {'limit': limit}) ?? [];
    return raw.whereType<Map<Object?, Object?>>().map(AssistantTask.fromDbMap).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> listNotifications({int limit = 30}) async {
    final raw =
        await _channel.invokeMethod<List<dynamic>>('listNotifications', {'limit': limit}) ?? [];
    return raw.whereType<Map<Object?, Object?>>().map(_stringKeyMap).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> listAppCapabilities() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('listAppCapabilities') ?? [];
    return raw.whereType<Map<Object?, Object?>>().map(_stringKeyMap).toList();
  }

  @override
  Future<String> upsertOvernightQueue({
    required String id,
    required String title,
    required String objective,
    required String status,
    required String checkpointJson,
  }) async {
    return await _channel.invokeMethod<String>('upsertOvernightQueue', {
          'id': id,
          'title': title,
          'objective': objective,
          'status': status,
          'checkpointJson': checkpointJson,
        }) ??
        id;
  }

  @override
  Future<List<Map<String, dynamic>>> listOvernightQueues({int limit = 30}) async {
    final raw = await _channel.invokeMethod<List<dynamic>>(
          'listOvernightQueues',
          {'limit': limit},
        ) ??
        [];
    return raw.whereType<Map<Object?, Object?>>().map(_stringKeyMap).toList();
  }

  @override
  Future<String> upsertProjectContext({
    required String id,
    required String title,
    required String summary,
    required String designNotes,
    required String lastDecision,
    String status = 'ACTIVE',
  }) async {
    return await _channel.invokeMethod<String>('upsertProjectContext', {
          'id': id,
          'title': title,
          'summary': summary,
          'designNotes': designNotes,
          'lastDecision': lastDecision,
          'status': status,
        }) ??
        id;
  }

  @override
  Future<List<Map<String, dynamic>>> listProjectContexts() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('listProjectContexts') ?? [];
    return raw.whereType<Map<Object?, Object?>>().map(_stringKeyMap).toList();
  }

  @override
  Future<String> upsertWebsiteMonitor({
    required String id,
    required String label,
    required String url,
  }) async {
    return await _channel.invokeMethod<String>('upsertWebsiteMonitor', {
          'id': id,
          'label': label,
          'url': url,
        }) ??
        id;
  }

  @override
  Future<List<Map<String, dynamic>>> listWebsiteMonitors() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('listWebsiteMonitors') ?? [];
    return raw.whereType<Map<Object?, Object?>>().map(_stringKeyMap).toList();
  }

  @override
  Future<void> upsertApproval({
    required String id,
    String? taskId,
    required String title,
    required String reason,
    required String status,
  }) async {
    await _channel.invokeMethod<void>('upsertApproval', {
      'id': id,
      'taskId': taskId,
      'title': title,
      'reason': reason,
      'status': status,
    });
  }

  @override
  Future<List<String>> listResolvedApprovalIds() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('listResolvedApprovalIds') ?? [];
    return raw.map((e) => e.toString()).toList();
  }

  @override
  Future<String> upsertAutomation({
    required String id,
    required String name,
    required String triggerType,
    required String command,
    bool isActive = true,
  }) async {
    return await _channel.invokeMethod<String>('upsertAutomation', {
          'id': id,
          'name': name,
          'triggerType': triggerType,
          'command': command,
          'isActive': isActive,
        }) ??
        id;
  }

  @override
  Future<List<Map<String, dynamic>>> listAutomations({int limit = 30}) async {
    final raw = await _channel.invokeMethod<List<dynamic>>('listAutomations', {'limit': limit}) ?? [];
    return raw.whereType<Map<Object?, Object?>>().map(_stringKeyMap).toList();
  }

  @override
  Future<bool> deleteAutomation(String id) async {
    return await _channel.invokeMethod<bool>('deleteAutomation', {'id': id}) ?? false;
  }

  @override
  Future<void> recordAutomationRun(String id) async {
    await _channel.invokeMethod<void>('recordAutomationRun', {'id': id});
  }

  @override
  Future<void> insertAuditLog(String action, String actor, String detail) async {
    await _channel.invokeMethod<void>(
      'insertAuditLog',
      {'action': action, 'actor': actor, 'detail': detail},
    );
  }

  @override
  Future<Map<String, dynamic>> dbStats() => _invokeMap('dbStats');
}
