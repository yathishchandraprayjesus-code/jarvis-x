import 'dart:convert';

import 'authorization_policy.dart';
import 'business_workspace.dart';
import 'delegation_engine.dart';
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
/// Enforces:
/// 1. Phone-native AI-to-AI orchestration via AccessibilityService (`send_prompt_to_ai_app`).
/// 2. External creative tools (Canva, Google Flow, CapCut, Adobe Express, Muse)
///    NEVER silently fall back to an internal generator.
/// 3. Fourthwall business audits report ONLY real observed data (never fake sales/orders).
/// 4. Routine actions run directly; sensitive writes persist approval state in SQLite.
class JarvisToolRegistry {
  JarvisToolRegistry({
    required this.bridge,
    required this.scheduler,
    required this.policy,
    required this.delegation,
    required this.business,
  });

  final JarvisBridge bridge;
  final ResourceScheduler scheduler;
  final AuthorizationPolicy policy;
  final DelegationEngine delegation;
  final BusinessWorkspace business;

  String declarationsJson() => jsonEncode(_declarations);

  static final List<Map<String, dynamic>> _declarations = [
    {
      'name': 'get_device_status',
      'description':
          'Check live permissions (granted/missing/restricted), screen vision status, installed AI/creative apps, Muse status, and Telugu/English TTS readiness.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'discover_ai_apps',
      'description':
          'Scan installed AI and creative apps on this phone (Muse, ChatGPT, Claude, Perplexity, Copilot, Gemini, Canva, CapCut, Adobe Express, Google Flow) and persist them.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'send_prompt_to_ai_app',
      'description':
          'PHONE-NATIVE AI-TO-AI: Launch an installed AI app (e.g. muse, chatgpt, claude, perplexity, copilot, google_flow), enter a prompt through its real UI using AccessibilityService, submit it, wait for the real response text to stabilize, and return ONLY what actually appeared on screen.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'app_key': {'type': 'STRING', 'description': 'muse, chatgpt, claude, perplexity, copilot, gemini_app, or google_flow'},
          'prompt': {'type': 'STRING'},
        },
        'required': ['app_key', 'prompt'],
      },
    },
    {
      'name': 'run_grace_of_lord_marketing',
      'description':
          'Run the autonomous multi-step GRACE OF LORD marketing delegation workflow: inspect real Fourthwall storefront, discover AI apps, coordinate Muse research (if accessible), stage real product photo in Canva, and optionally stage Google Flow video prompt.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'objective': {'type': 'STRING'},
          'include_video': {'type': 'BOOLEAN'},
        },
        'required': ['objective'],
      },
    },
    {
      'name': 'audit_fourthwall_storefront',
      'description':
          'Audit the real HTTPS Fourthwall storefront homepage and sample real product pages for missing titles, prices, descriptions, or images.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'url': {'type': 'STRING'},
        },
      },
    },
    {
      'name': 'detect_muse',
      'description': 'Check whether the Muse app is installed on this phone and what supported launch channel is available.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'open_muse_workflow',
      'description': 'Open the installed Muse app (or muse.ai in browser), staging any optional prompt on clipboard.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'prompt': {'type': 'STRING'},
        },
      },
    },
    {
      'name': 'inspect_screen',
      'description':
          'Read visible text labels, hints, buttons, inputs, and coordinates from the active Android screen using Accessibility.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'click_screen_element',
      'description': 'Tap a visible button or text label on the active screen and verify whether the screen updated.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'label': {'type': 'STRING'},
          'long_click': {'type': 'BOOLEAN'},
        },
        'required': ['label'],
      },
    },
    {
      'name': 'type_screen_text',
      'description': 'Type text into a visible input field (label, hintText, or ID) and verify the resulting text.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'target': {'type': 'STRING'},
          'text': {'type': 'STRING'},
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
          'action': {'type': 'STRING'},
        },
        'required': ['action'],
      },
    },
    {
      'name': 'open_app',
      'description': 'Launch any installed app by name or package. Opening an app is NOT final task completion.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'app_name': {'type': 'STRING'},
        },
        'required': ['app_name'],
      },
    },
    {
      'name': 'search_web',
      'description': 'Open a Google search in Chrome.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'query': {'type': 'STRING'},
        },
        'required': ['query'],
      },
    },
    {
      'name': 'play_media',
      'description': 'Open YouTube search results for a song or video.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'query': {'type': 'STRING'},
        },
        'required': ['query'],
      },
    },
    {
      'name': 'control_media',
      'description': 'Control active media playback or volume: play, pause, resume, toggle, next, previous, volume_up, volume_down, mute.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'action': {'type': 'STRING'},
        },
        'required': ['action'],
      },
    },
    {
      'name': 'dial_contact',
      'description': 'Resolve an English or Telugu contact name and open the Android dialer (safe ACTION_DIAL handoff).',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'contact_name': {'type': 'STRING'},
          'phone_number': {'type': 'STRING'},
        },
        'required': ['contact_name'],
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
      'description': 'Prepare or send a WhatsApp message respecting AuthorizationPolicy and header verification.',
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
      'name': 'get_latest_product',
      'description': 'Read the most recently fetched real storefront product metadata and local image filename.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'fetch_product_details',
      'description': 'Fetch real product info and download the real product photograph from an HTTPS storefront URL.',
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
      'description': 'Open real Canva with design brief and real product photo. NEVER substitute internal generator.',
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
      'name': 'open_adobe_express_workflow',
      'description': 'Open real Adobe Express with design brief and real product photo. NEVER substitute internal generator.',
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
      'description': 'Open Google Flow in Chrome and stage prompt via clipboard/Accessibility. NEVER substitute internal generator.',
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
      'description': 'Open real CapCut with editing brief and optional video or real product image. NEVER substitute internal generator.',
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
      'description': 'Scan MediaStore to verify a newly exported image/video and close matching waiting workflow tasks.',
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
          'type': {'type': 'STRING'},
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
      'description': 'List active, paused, waiting, completed, and failed tasks in JARVIS X.',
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
        final muse = await bridge.detectMuse();
        return ToolDispatchResult(
          payload: {
            'ok': true,
            'permissions': perms
                .map((p) => {'key': p.key, 'state': p.state, 'bucket': p.effectiveBucket})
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
              'has_cached_frame': vision.hasCachedFrame,
              'detail': vision.detail,
            },
            'muse': muse,
            'installed_apps': apps,
            'authorization': {
              'auto_execute_routine': policy.autoExecuteRoutine,
              'messaging_policy': policy.messagingPolicy.wire,
            },
          },
        );

      case 'discover_ai_apps':
        final apps = await bridge.discoverAiApps();
        return ToolDispatchResult(
          payload: {'ok': true, 'count': apps.length, 'apps': apps},
          statusBadge: 'AI apps synced',
        );

      case 'send_prompt_to_ai_app':
        final appKey = args['app_key']?.toString() ?? '';
        final prompt = args['prompt']?.toString() ?? '';
        final res = await bridge.sendPromptToPhoneAiApp(appKey: appKey, prompt: prompt);
        final status = res['status']?.toString() ?? '';
        await bridge.insertAuditLog('ai_to_ai.$appKey', 'phone_native_bridge', status);
        return ToolDispatchResult(
          payload: res,
          statusBadge: switch (status) {
            'RESPONSE_CAPTURED' => 'Response captured',
            'AUTH_OR_CHECK_REQUIRED' => 'Sign-in required',
            'ACCESSIBILITY_NOT_BOUND' => 'Device control off',
            'SUBMIT_CONTROL_NOT_FOUND' => 'Tap Send in app',
            _ => res['ok'] == true ? 'Done' : 'Needs attention',
          },
        );

      case 'run_grace_of_lord_marketing':
        final objective = args['objective']?.toString() ?? 'Prepare today\'s GRACE OF LORD marketing';
        final includeVideo = args['include_video'] == true;
        final wf = await delegation.runGraceOfLordMarketingWorkflow(
          storefrontUrl: business.storefrontUrl,
          objective: objective,
          includeVideo: includeVideo,
        );
        return ToolDispatchResult(
          payload: {
            'ok': wf.stage != DelegationStage.failed,
            'workflow_id': wf.id,
            'stage': wf.stage.name,
            'review_summary': wf.reviewSummary,
            'steps': wf.steps.map((s) => s.toJson()).toList(),
            'reason': 'GRACE OF LORD workflow (${wf.stage.label}): ${wf.reviewSummary}',
          },
          statusBadge: wf.stage.label,
        );

      case 'audit_fourthwall_storefront':
        final url = args['url']?.toString().trim().isNotEmpty == true
            ? args['url']!.toString().trim()
            : business.storefrontUrl;
        if (url.isEmpty) {
          return const ToolDispatchResult(
            payload: {
              'ok': false,
              'reason': 'Save your HTTPS Fourthwall URL in the Business sheet or pass it in the message.',
            },
          );
        }
        await business.saveStorefrontUrl(url);
        final res = await business.runAudit();
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'Storefront audited' : 'Audit failed',
        );

      case 'detect_muse':
        final res = await bridge.detectMuse();
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['native_app_installed'] == true ? 'Muse installed' : 'Muse web ready',
        );

      case 'open_muse_workflow':
        final res = await bridge.launchMuseWorkflow(prompt: args['prompt']?.toString());
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['status'] == 'OPENED_MUSE_APP'
              ? 'Opened Muse app'
              : (res['ok'] == true ? 'Opened muse.ai' : 'Muse unavailable'),
        );

      case 'inspect_screen':
        return ToolDispatchResult(payload: await bridge.inspectScreen());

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
        return ToolDispatchResult(payload: res, statusBadge: res['ok'] == true ? 'Navigated' : null);

      case 'open_app':
        final res = await bridge.openApp(args['app_name']?.toString() ?? '');
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'Opened app' : 'App missing',
        );

      case 'search_web':
        final res = await bridge.searchWeb(args['query']?.toString() ?? '');
        return ToolDispatchResult(payload: res, statusBadge: res['ok'] == true ? 'Search opened' : null);

      case 'play_media':
        final res = await bridge.playMedia(args['query']?.toString() ?? '');
        return ToolDispatchResult(payload: res, statusBadge: res['ok'] == true ? 'Media opened' : null);

      case 'control_media':
        final res = await bridge.controlMedia(args['action']?.toString() ?? '');
        return ToolDispatchResult(payload: res, statusBadge: res['ok'] == true ? 'Media updated' : null);

      case 'dial_contact':
        return _handleDial(args);

      case 'resolve_contact':
        return ToolDispatchResult(payload: await bridge.resolveContacts(args['name']?.toString() ?? ''));

      case 'send_whatsapp_message':
        return _handleWhatsApp(args);

      case 'get_latest_product':
        return ToolDispatchResult(payload: await bridge.getLatestProduct());

      case 'fetch_product_details':
        var url = args['url']?.toString().trim() ?? '';
        if (url.isEmpty) url = business.storefrontUrl;
        if (url.isEmpty) {
          return const ToolDispatchResult(
            payload: {
              'ok': false,
              'reason': 'No storefront URL is saved yet. Save it in Business Workspace or share the HTTPS link.',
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

      case 'open_adobe_express_workflow':
        final res = await bridge.launchAdobeExpressWorkflow(
          brief: args['brief']?.toString() ?? '',
          productImageName: args['product_image_filename']?.toString(),
        );
        final started = (res['started_at_ms'] as num?)?.toInt();
        if (res['ok'] == true && started != null) {
          await scheduler.createExternalTask(
            title: 'Adobe Express Export',
            agent: 'creative_adobe',
            externalTool: 'Adobe Express',
            summary: res['reason']?.toString() ?? 'Opened Adobe Express',
            startedAtMs: started,
          );
        }
        await bridge.insertAuditLog('creative.adobe_express', 'tool_registry', res['status']?.toString() ?? '');
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'Opened Adobe Express' : 'Adobe Express unavailable',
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
          statusBadge: res['ok'] == true
              ? (res['prompt_staged_in_ui'] == true ? 'Flow prompt staged' : 'Opened Google Flow')
              : 'Flow launch failed',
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
        final verified = res['verified'] == true || ((res['count'] as num?)?.toInt() ?? 0) > 0;
        if (verified) {
          await scheduler.completeExternalWorkflows(
            sinceMs,
            res['reason']?.toString() ?? 'Verified export',
          );
        }
        return ToolDispatchResult(
          payload: res,
          statusBadge: verified ? 'Export verified' : 'No export yet',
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

  Future<ToolDispatchResult> _handleDial(Map<String, dynamic> args) async {
    var name = args['contact_name']?.toString().trim() ?? '';
    var phone = args['phone_number']?.toString().trim() ?? '';
    if (phone.isEmpty && name.isNotEmpty) {
      final lookup = await bridge.resolveContacts(name);
      if (lookup['ok'] != true) {
        return ToolDispatchResult(payload: lookup, statusBadge: 'Contacts needed');
      }
      final matches = (lookup['matches'] as List?)?.whereType<Map>().toList() ?? [];
      if (matches.isEmpty) {
        return ToolDispatchResult(payload: {'ok': false, 'reason': 'No contact matched "$name".'});
      }
      if (matches.length > 1) {
        return ToolDispatchResult(
          payload: {
            'ok': false,
            'reason': 'Multiple contacts matched "$name". Ask which one to call.',
            'matches': matches,
          },
        );
      }
      name = matches.first['name']?.toString() ?? name;
      phone = matches.first['phone']?.toString() ?? '';
    }
    final res = await bridge.dialContact(phoneNumber: phone, displayName: name);
    return ToolDispatchResult(
      payload: res,
      statusBadge: res['ok'] == true ? 'Dialer opened' : 'Dial failed',
    );
  }

  Future<ToolDispatchResult> _handleWhatsApp(Map<String, dynamic> args) async {
    var name = args['contact_name']?.toString().trim() ?? '';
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
      name = matches.first['name']?.toString().trim() ?? name;
      phone = matches.first['phone']?.toString() ?? '';
    }

    final autoAuthorized = policy.shouldAutoSendWhatsApp(name);
    if (!autoAuthorized) {
      final taskId = 'task_wa_${DateTime.now().millisecondsSinceEpoch}';
      final approvalId = 'appr_${DateTime.now().millisecondsSinceEpoch}';
      final approval = ApprovalRequest(
        id: approvalId,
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
      await bridge.upsertApproval(
        id: approvalId,
        taskId: taskId,
        title: approval.title,
        reason: message,
        status: 'PENDING',
      );
      await scheduler.registerWaitingTask(
        id: taskId,
        title: 'WhatsApp to $name',
        assignedAgent: 'whatsapp',
        summary: message,
        stepLabel: 'Waiting for one-time send confirmation',
        requiresApproval: true,
      );
      return ToolDispatchResult(
        payload: {
          'ok': true,
          'status': 'AWAITING_USER_APPROVAL',
          'reason': 'Ready to send to "$name" — tap Approve once to send.',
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
