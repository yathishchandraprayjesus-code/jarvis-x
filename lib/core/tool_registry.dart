import 'dart:convert';

import 'models.dart';
import 'native_bridge.dart';
import 'resource_scheduler.dart';

class ToolDispatchResult {
  const ToolDispatchResult({
    required this.payload,
    this.statusBadge,
    this.approval,
    this.verifyExportSinceMs,
  });

  final Map<String, dynamic> payload;
  final String? statusBadge;
  final ApprovalRequest? approval;
  final int? verifyExportSinceMs;
}

/// Defines Gemini function declarations and executes real device tools.
///
/// Hard policy rules enforced here:
/// 1. When Canva, Google Flow, or CapCut is requested, launch ONLY that real
///    tool — never substitute an internal generator.
/// 2. Opening an app is never reported as task completion.
/// 3. Sending WhatsApp messages requires Trusted Contact match OR explicit
///    in-chat approval before any Send tap occurs.
class JarvisToolRegistry {
  JarvisToolRegistry({
    required this.bridge,
    required this.scheduler,
  });

  final JarvisBridge bridge;
  final ResourceScheduler scheduler;

  /// Declarations sent to Gemini generateContent tools[].
  String declarationsJson() => jsonEncode(_declarations);

  static final List<Map<String, dynamic>> _declarations = [
    {
      'name': 'get_device_status',
      'description':
          'Check live permissions (mic, accessibility, media, contacts, notifications), screen vision status, installed apps, and voice/Telugu TTS readiness.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'inspect_screen',
      'description':
          'Read visible text labels, buttons, inputs, and coordinates from the active Android screen using Accessibility.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'click_screen_element',
      'description':
          'Tap a visible button or text label on the active screen and verify whether the screen updated.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'label': {'type': 'STRING', 'description': 'Visible label, content description, or view ID.'},
          'long_click': {'type': 'BOOLEAN'},
        },
        'required': ['label'],
      },
    },
    {
      'name': 'type_screen_text',
      'description':
          'Type text into a visible input field on screen and verify the resulting field contents.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'target': {'type': 'STRING', 'description': 'Hint, label, or ID of the editable field (leave empty for first editable field).'},
          'text': {'type': 'STRING', 'description': 'Exact text to enter.'},
        },
        'required': ['text'],
      },
    },
    {
      'name': 'scroll_screen',
      'description': 'Scroll the active screen forward (down) or backward (up) and verify whether content changed.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'direction': {'type': 'STRING', 'description': 'forward or backward'},
        },
        'required': ['direction'],
      },
    },
    {
      'name': 'navigate_device',
      'description': 'Perform Android global navigation: back, home, or recents.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'action': {'type': 'STRING', 'description': 'back, home, or recents'},
        },
        'required': ['action'],
      },
    },
    {
      'name': 'open_app',
      'description':
          'Launch an installed app by name or package. NOTE: Opening an app is NOT task completion; inspect and interact next if a goal was requested.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'app_name': {'type': 'STRING'},
        },
        'required': ['app_name'],
      },
    },
    {
      'name': 'resolve_contact',
      'description': 'Look up English or Telugu contact names and phone numbers.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'name': {'type': 'STRING'},
        },
        'required': ['name'],
      },
    },
    {
      'name': 'send_whatsapp_message',
      'description':
          'Prepare or send a WhatsApp message. Always requires a resolved phone number and respects Trusted Contacts approval policy.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'contact_name': {'type': 'STRING'},
          'phone_number': {'type': 'STRING'},
          'message': {'type': 'STRING'},
        },
        'required': ['contact_name', 'message'],
      },
    },
    {
      'name': 'fetch_product_details',
      'description':
          'Fetch real product title, price, description, and download the real product photograph from an HTTPS storefront/product URL.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'url': {'type': 'STRING'},
        },
        'required': ['url'],
      },
    },
    {
      'name': 'open_canva_workflow',
      'description':
          'Open the real Canva app with a staged design brief and optional real product image filename. NEVER substitute an internal generator.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'brief': {'type': 'STRING'},
          'product_image_filename': {'type': 'STRING'},
        },
        'required': ['brief'],
      },
    },
    {
      'name': 'open_google_flow_workflow',
      'description':
          'Open Google Flow in Chrome with the video prompt copied to clipboard. NEVER substitute an internal generator.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'prompt': {'type': 'STRING'},
        },
        'required': ['prompt'],
      },
    },
    {
      'name': 'open_capcut_workflow',
      'description':
          'Open the real CapCut app with an editing brief and optional workspace video filename. NEVER substitute an internal generator.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'brief': {'type': 'STRING'},
          'video_filename': {'type': 'STRING'},
        },
        'required': ['brief'],
      },
    },
    {
      'name': 'verify_recent_export',
      'description': 'Scan MediaStore to verify whether a new image or video was exported since the creative workflow started.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'since_epoch_ms': {'type': 'INTEGER'},
        },
        'required': ['since_epoch_ms'],
      },
    },
    {
      'name': 'save_memory',
      'description': 'Save a durable user fact, preference, storefront URL, or brand detail in SQLite memory.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'key': {'type': 'STRING'},
          'value': {'type': 'STRING'},
          'type': {'type': 'STRING', 'description': 'preference, brand, contact, or general'},
        },
        'required': ['key', 'value'],
      },
    },
    {
      'name': 'search_memory',
      'description': 'Search saved user memories and facts.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'query': {'type': 'STRING'},
        },
        'required': ['query'],
      },
    },
    {
      'name': 'list_recent_notifications',
      'description': 'Read recent notifications saved locally from NotificationListenerService.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'list_tasks',
      'description': 'List active, paused, completed, and failed tasks in JARVIS X.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
  ];

  Future<ToolDispatchResult> dispatch(String name, Map<String, dynamic> args) async {
    switch (name) {
      case 'get_device_status':
        final perms = await bridge.getPermissionsSnapshot();
        final voice = await bridge.getVoiceStatus();
        final vision = await bridge.getScreenVisionStatus();
        final apps = await bridge.discoverInstalledApps();
        return ToolDispatchResult(
          payload: {
            'ok': true,
            'permissions': perms
                .map((p) => {'key': p.key, 'state': p.state})
                .toList(),
            'voice': {
              'locale': voice.locale,
              'recognizer_available': voice.recognizerAvailable,
              'tts_ready': voice.ttsReady,
              'telugu_tts': voice.ttsTeluguStatus,
            },
            'screen_vision': {
              'active': vision.active,
              'paused': vision.paused,
              'detail': vision.detail,
            },
            'installed_apps': apps,
          },
        );

      case 'inspect_screen':
        final res = await bridge.inspectScreen();
        return ToolDispatchResult(payload: res);

      case 'click_screen_element':
        final res = await bridge.clickText(
          args['label']?.toString() ?? '',
          longClick: args['long_click'] == true,
        );
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['verified'] == true ? 'Verified tap' : (res['ok'] == true ? 'Tap unverified' : null),
        );

      case 'type_screen_text':
        final res = await bridge.typeText(
          args['target']?.toString() ?? '',
          args['text']?.toString() ?? '',
        );
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['verified'] == true ? 'Verified text' : null,
        );

      case 'scroll_screen':
        final res = await bridge.scroll(args['direction']?.toString() ?? 'forward');
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['verified'] == true ? 'Scrolled' : null,
        );

      case 'navigate_device':
        final res = await bridge.navigateGlobal(args['action']?.toString() ?? 'back');
        return ToolDispatchResult(payload: res);

      case 'open_app':
        final res = await bridge.openApp(args['app_name']?.toString() ?? '');
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'Opened app' : 'App missing',
        );

      case 'resolve_contact':
        final res = await bridge.resolveContacts(args['name']?.toString() ?? '');
        return ToolDispatchResult(payload: res);

      case 'send_whatsapp_message':
        return _handleWhatsApp(args);

      case 'fetch_product_details':
        var url = args['url']?.toString().trim() ?? '';
        if (url.isEmpty) {
          url = (await bridge.getSetting('business_storefront_url')) ?? '';
        }
        if (url.isEmpty) {
          return const ToolDispatchResult(
            payload: {
              'ok': false,
              'reason': 'No business storefront URL is saved yet. Ask the user for their HTTPS website URL.',
            },
          );
        }
        final res = await bridge.fetchProductFromUrl(url);
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'Real product loaded' : null,
        );

      case 'open_canva_workflow':
        final res = await bridge.launchCanvaWorkflow(
          brief: args['brief']?.toString() ?? '',
          productImageName: args['product_image_filename']?.toString(),
        );
        final started = (res['started_at_ms'] as num?)?.toInt();
        if (res['ok'] == true && started != null) {
          await scheduler.createExternalTask(
            title: 'Canva Design Export',
            agent: 'creative_canva',
            externalTool: 'Canva',
            summary: res['reason']?.toString() ?? 'Opened Canva',
            startedAtMs: started,
          );
        }
        await bridge.insertAuditLog('creative.canva', 'tool_registry', res['status']?.toString() ?? '');
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'Opened Canva' : 'Canva unavailable',
          verifyExportSinceMs: res['ok'] == true ? started : null,
        );

      case 'open_google_flow_workflow':
        final res = await bridge.launchGoogleFlowWorkflow(
          prompt: args['prompt']?.toString() ?? '',
        );
        final started = (res['started_at_ms'] as num?)?.toInt();
        if (res['ok'] == true && started != null) {
          await scheduler.createExternalTask(
            title: 'Google Flow Video Export',
            agent: 'creative_flow',
            externalTool: 'Google Flow',
            summary: res['reason']?.toString() ?? 'Opened Google Flow',
            startedAtMs: started,
          );
        }
        await bridge.insertAuditLog('creative.google_flow', 'tool_registry', res['status']?.toString() ?? '');
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'Opened Google Flow' : 'Flow launch failed',
          verifyExportSinceMs: res['ok'] == true ? started : null,
        );

      case 'open_capcut_workflow':
        final res = await bridge.launchCapCutWorkflow(
          brief: args['brief']?.toString() ?? '',
          videoFilename: args['video_filename']?.toString(),
        );
        final started = (res['started_at_ms'] as num?)?.toInt();
        if (res['ok'] == true && started != null) {
          await scheduler.createExternalTask(
            title: 'CapCut Video Export',
            agent: 'creative_capcut',
            externalTool: 'CapCut',
            summary: res['reason']?.toString() ?? 'Opened CapCut',
            startedAtMs: started,
          );
        }
        await bridge.insertAuditLog('creative.capcut', 'tool_registry', res['status']?.toString() ?? '');
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'Opened CapCut' : 'CapCut unavailable',
          verifyExportSinceMs: res['ok'] == true ? started : null,
        );

      case 'verify_recent_export':
        final sinceMs = (args['since_epoch_ms'] as num?)?.toInt() ??
            (DateTime.now().millisecondsSinceEpoch - 30 * 60 * 1000);
        final res = await bridge.scanRecentExports(sinceMs);
        final count = (res['count'] as num?)?.toInt() ?? 0;
        return ToolDispatchResult(
          payload: res,
          statusBadge: count > 0 ? 'Export verified' : 'No export yet',
        );

      case 'save_memory':
        final id = await bridge.saveMemory(
          args['key']?.toString() ?? '',
          args['value']?.toString() ?? '',
          memoryType: args['type']?.toString() ?? 'general',
        );
        return ToolDispatchResult(payload: {'ok': id.isNotEmpty, 'id': id}, statusBadge: 'Remembered');

      case 'search_memory':
        final rows = await bridge.searchMemories(args['query']?.toString() ?? '');
        return ToolDispatchResult(payload: {'ok': true, 'memories': rows});

      case 'list_recent_notifications':
        final rows = await bridge.listNotifications(limit: 20);
        return ToolDispatchResult(payload: {'ok': true, 'notifications': rows});

      case 'list_tasks':
        return ToolDispatchResult(
          payload: {
            'ok': true,
            'tasks': scheduler.tasks
                .take(15)
                .map((t) => {
                      'id': t.id,
                      'title': t.title,
                      'status': t.status.wire,
                      'progress': t.progress,
                      'step': t.stepLabel,
                    })
                .toList(),
          },
        );

      default:
        return ToolDispatchResult(payload: {'ok': false, 'reason': 'Unknown tool: $name'});
    }
  }

  Future<ToolDispatchResult> _handleWhatsApp(Map<String, dynamic> args) async {
    final name = args['contact_name']?.toString().trim() ?? '';
    var phone = args['phone_number']?.toString().trim() ?? '';
    final message = args['message']?.toString().trim() ?? '';
    if (name.isEmpty || message.isEmpty) {
      return const ToolDispatchResult(
        payload: {'ok': false, 'reason': 'Recipient name and message body are required.'},
      );
    }
    if (phone.isEmpty) {
      final lookup = await bridge.resolveContacts(name);
      if (lookup['ok'] != true) {
        return ToolDispatchResult(payload: lookup, statusBadge: 'Contacts needed');
      }
      final matches = (lookup['matches'] as List?)?.whereType<Map>().toList() ?? [];
      if (matches.isEmpty) {
        return ToolDispatchResult(
          payload: {'ok': false, 'reason': 'No contact matched "$name".'},
        );
      }
      if (matches.length > 1) {
        return ToolDispatchResult(
          payload: {
            'ok': false,
            'reason': 'Multiple contacts matched "$name". Ask the user which one to message.',
            'matches': matches,
          },
        );
      }
      phone = matches.first['phone']?.toString() ?? '';
    }

    final trustedRaw = (await bridge.getSetting('trusted_whatsapp_contacts')) ?? '';
    final trustedList = trustedRaw
        .split(',')
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final isTrusted = trustedList.contains(name.toLowerCase());

    if (!isTrusted) {
      final taskId = 'task_wa_${DateTime.now().millisecondsSinceEpoch}';
      final approval = ApprovalRequest(
        id: 'appr_${DateTime.now().millisecondsSinceEpoch}',
        taskId: taskId,
        title: 'Send WhatsApp to $name',
        description: '"$message"\n($phone)',
        actionType: 'whatsapp_send',
        payload: {
          'contact_name': name,
          'phone_number': phone,
          'message': message,
        },
      );
      await bridge.upsertTask(
        AssistantTask(
          id: taskId,
          title: 'WhatsApp to $name',
          status: TaskStatus.waiting,
          assignedAgent: 'whatsapp',
          summary: message,
          requiresApproval: true,
          policyCategory: 'CATEGORY_C_SENSITIVE_WRITE',
        ),
      );
      return ToolDispatchResult(
        payload: {
          'ok': true,
          'status': 'AWAITING_USER_APPROVAL',
          'reason': 'Paused for user approval before sending WhatsApp message to "$name".',
        },
        statusBadge: 'Needs approval',
        approval: approval,
      );
    }

    final res = await bridge.executeWhatsAppMessage(
      contactName: name,
      phoneNumber: phone,
      body: message,
      autoSendAuthorized: true,
    );
    return ToolDispatchResult(
      payload: res,
      statusBadge: res['verified_sent'] == true ? 'Verified sent' : 'Draft ready',
    );
  }
}
