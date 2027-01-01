import 'dart:async';
import 'dart:convert';

import 'adaptive_prompt_engine.dart';
import 'ai_supervisor.dart';
import 'authorization_policy.dart';
import 'business_workspace.dart';
import 'collaboration_engine.dart';
import 'delegation_engine.dart';
import 'evolution_engine.dart';
import 'models.dart';
import 'native_bridge.dart';
import 'reminder_engine.dart';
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
/// 5. Every dispatch records real timing/outcome telemetry into EvolutionEngine.
class JarvisToolRegistry {
  JarvisToolRegistry({
    required this.bridge,
    required this.scheduler,
    required this.policy,
    required this.delegation,
    required this.business,
    this.evolution,
    this.promptEngine,
    this.supervisor,
    this.collaboration,
    this.reminders,
  });

  final JarvisBridge bridge;
  int _idSeq = 0;
  String _nextId(String prefix) => '${prefix}_${DateTime.now().millisecondsSinceEpoch}_${++_idSeq}';
  final ResourceScheduler scheduler;
  final AuthorizationPolicy policy;
  final DelegationEngine delegation;
  final BusinessWorkspace business;
  final EvolutionEngine? evolution;
  final AdaptivePromptEngine? promptEngine;
  final AiSupervisor? supervisor;
  final CollaborationEngine? collaboration;
  final ReminderEngine? reminders;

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
          'extra_media_filenames': {
            'type': 'ARRAY',
            'items': {'type': 'STRING'},
          },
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
    {
      'name': 'retry_task',
      'description': 'Retry an interrupted or failed task using its registered recovery handler.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'task_id': {'type': 'STRING'},
        },
        'required': ['task_id'],
      },
    },
    {
      'name': 'cancel_ai_session',
      'description': 'Cancel an active phone-native AI-to-AI Accessibility wait/polling session.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'detect_dialogs_and_errors',
      'description': 'Inspect the active Android screen for permission/alert dialogs and visible error banners.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'generate_social_content_pack',
      'description': 'Generate a factual US/UK organic social content pack (Instagram/TikTok/Shorts/Pinterest hooks & captions) strictly from real GRACE OF LORD storefront data.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'objective': {'type': 'STRING'},
        },
      },
    },
    {
      'name': 'pc_status',
      'description': 'Check connectivity and capabilities of the paired Windows PC Companion.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'pc_open_url',
      'description': 'Open an https:// URL in the default browser on the paired Windows PC.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'url': {'type': 'STRING'},
        },
        'required': ['url'],
      },
    },
    {
      'name': 'pc_open_app',
      'description': 'Launch an allowlisted Windows app (chrome, msedge, notepad, explorer, calc, code, mspaint) on the paired PC.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'app': {'type': 'STRING'},
        },
        'required': ['app'],
      },
    },
    {
      'name': 'pc_list_files',
      'description': 'List files inside the sandboxed JARVIS_PC_WORKSPACE on the paired Windows PC.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'path': {'type': 'STRING'},
        },
      },
    },
    {
      'name': 'pc_read_file',
      'description': 'Read a text/markdown/csv/json file inside JARVIS_PC_WORKSPACE on the paired Windows PC.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'path': {'type': 'STRING'},
        },
        'required': ['path'],
      },
    },
    {
      'name': 'pc_write_file',
      'description': 'Write a text/markdown/csv/json file inside JARVIS_PC_WORKSPACE on the paired Windows PC.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'path': {'type': 'STRING'},
          'content': {'type': 'STRING'},
        },
        'required': ['path', 'content'],
      },
    },
    {
      'name': 'pc_summarize_document',
      'description': 'Summarize line count, word count, headings, and preview of a document in JARVIS_PC_WORKSPACE.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'path': {'type': 'STRING'},
        },
        'required': ['path'],
      },
    },
    {
      'name': 'pc_run_workflow',
      'description': 'Run a multi-step allowlisted workflow on the paired Windows PC Companion.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'steps_json': {'type': 'STRING', 'description': 'JSON array of {action, args} steps.'},
        },
        'required': ['steps_json'],
      },
    },
    {
      'name': 'check_fourthwall_orders',
      'description':
          'Open the official Fourthwall dashboard in Chrome to inspect visible authorized orders/visitors via Accessibility (never invents orders) and combine with a factual public storefront audit.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'continue_latest_workflow',
      'description': 'Continue the most recent waiting, paused, or failed autonomous campaign workflow (checks real exports or retries cleanly).',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'improve_latest_workflow',
      'description': 'Improve the latest campaign/workflow output using recorded weaknesses and optional user critique ("Make it better").',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'feedback': {'type': 'STRING'},
        },
      },
    },
    {
      'name': 'customize_prompt',
      'description': 'Transform a short user instruction into a task-specific, tool-tailored brief with zero-budget US/UK rules and quality criteria.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'instruction': {'type': 'STRING'},
          'task_type': {'type': 'STRING'},
          'target_tool': {'type': 'STRING'},
        },
        'required': ['instruction', 'target_tool'],
      },
    },
    {
      'name': 'record_user_preference',
      'description': 'Save real user feedback or creative/communication preference (inspectable and deletable by the user).',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'note': {'type': 'STRING'},
          'positive': {'type': 'BOOLEAN'},
        },
        'required': ['note'],
      },
    },
    {
      'name': 'supervise_ai_task',
      'description':
          'Supervise an AI app task end-to-end: customize prompt, send to primary app (e.g. Muse), inspect actual response, send corrective follow-ups up to 3 rounds, and fail over to alternate capable apps if blocked or weak.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'goal': {'type': 'STRING'},
          'task_type': {'type': 'STRING'},
          'primary_app_key': {'type': 'STRING'},
          'max_rounds': {'type': 'INTEGER'},
        },
        'required': ['goal', 'primary_app_key'],
      },
    },
    {
      'name': 'inspect_creative_export',
      'description':
          'Inspect real MediaStore exports with strict file-size and MIME quality gates and report honestly whether pixel-level Screen Vision inspection is available.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'since_epoch_ms': {'type': 'INTEGER'},
          'expected_kind': {'type': 'STRING', 'description': 'image | video | any'},
        },
      },
    },
    {
      'name': 'get_supervisor_report',
      'description':
          'Return active supervision transcripts, blockers, and assumptions recorded under the 5-minute no-reply continuation policy.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'run_chatgpt_antigravity_collab',
      'description':
          'Run the honest 5-step ChatGPT <-> Google Antigravity collaboration loop: real ChatGPT guidance -> stage prompt on paired PC Companion -> read actual result.md -> return evidence to ChatGPT for review.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'objective': {'type': 'STRING'},
          'project_context': {'type': 'STRING'},
          'errors_or_logs': {'type': 'STRING'},
          'max_cycles': {'type': 'INTEGER'},
        },
        'required': ['objective'],
      },
    },
    {
      'name': 'ask_chatgpt_review',
      'description': 'Ask the installed ChatGPT Android app for analysis, prompt engineering, or independent review.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'prompt': {'type': 'STRING'},
        },
        'required': ['prompt'],
      },
    },
    {
      'name': 'stage_antigravity_task',
      'description': 'Stage a ChatGPT-approved implementation prompt into the paired Windows PC Companion workspace for Google Antigravity.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'prompt': {'type': 'STRING'},
          'objective': {'type': 'STRING'},
        },
        'required': ['prompt'],
      },
    },
    {
      'name': 'set_reminder',
      'description': 'Save a timed reminder or recurring scheduled task with missed-task recovery and Keyguard lock-screen awareness.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'title': {'type': 'STRING'},
          'command': {'type': 'STRING'},
          'delay_minutes': {'type': 'INTEGER'},
          'repeat_interval_minutes': {'type': 'INTEGER'},
        },
        'required': ['command', 'delay_minutes'],
      },
    },
    {
      'name': 'list_reminders',
      'description': 'List pending, deferred, recovered, completed, and failed reminders.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'cancel_reminder',
      'description': 'Cancel a saved reminder by ID.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'id': {'type': 'STRING'},
        },
        'required': ['id'],
      },
    },
    {
      'name': 'classify_app_approval',
      'description': 'Inspect an in-app approval dialog and classify whether it is ROUTINE_SAFE or USER_APPROVAL_REQUIRED (never bypasses OS, auth, financial, or security prompts).',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'app_package': {'type': 'STRING'},
          'dialog_text': {'type': 'STRING'},
        },
        'required': ['dialog_text'],
      },
    },
    {
      'name': 'open_social_post_workflow',
      'description': 'Prepare caption/hashtags and real product/user media and open the exact requested social platform (Instagram, YouTube, Facebook, TikTok, Pinterest, X, LinkedIn). Never substitutes Samsung Messages and never fabricates published status.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'platform': {'type': 'STRING'},
          'caption': {'type': 'STRING'},
          'media_filename': {'type': 'STRING'},
        },
        'required': ['platform', 'caption'],
      },
    },
    {
      'name': 'list_media_assets',
      'description': 'List user-uploaded photos/videos and cached real storefront images available in jarvis_workspace.',
      'parameters': {'type': 'OBJECT', 'properties': {}},
    },
    {
      'name': 'plan_batch_video_campaign',
      'description': 'Decompose a multi-video request (e.g. create three product videos, edit in CapCut, prepare captions, publish) into tracked dependent tasks without restarting completed steps.',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'objective': {'type': 'STRING'},
          'video_count': {'type': 'INTEGER'},
          'platform': {'type': 'STRING'},
        },
        'required': ['objective'],
      },
    },
    {
      'name': 'send_sms_draft',
      'description': 'Resolve a real permitted Android contact and open an SMS draft via ACTION_SENDTO (smsto:). Never invents contacts and never claims the SMS was sent (delivery_state: HANDED_OFF).',
      'parameters': {
        'type': 'OBJECT',
        'properties': {
          'contact_name': {'type': 'STRING'},
          'phone_number': {'type': 'STRING'},
          'message': {'type': 'STRING'},
        },
        'required': ['message'],
      },
    },
  ];

  Future<ToolDispatchResult> dispatch(String name, Map<String, dynamic> args) async {
    final sw = Stopwatch()..start();
    final result = await _dispatchInner(name, args);
    sw.stop();
    if (evolution != null &&
        name != 'run_self_diagnosis' &&
        name != 'create_evolution_checkpoint' &&
        name != 'compare_evolution_checkpoint' &&
        name != 'rollback_evolution_checkpoint') {
      final ok = result.payload['ok'] != false;
      final appKey = args['app_key']?.toString();
      final status = result.payload['status']?.toString() ?? result.statusBadge ?? '';
      final errCode = result.payload['error_code']?.toString() ?? (!ok ? status : '');
      final rootCause = !ok ? (result.payload['reason']?.toString() ?? '') : '';
      final verified = result.payload['verified'] == true ||
          result.payload['verified_sent'] == true ||
          status == 'RESPONSE_CAPTURED';
      await evolution!.recordToolRun(
        toolName: name,
        appKey: appKey,
        ok: ok,
        durationMs: sw.elapsedMilliseconds,
        status: status,
        errorCode: errCode,
        rootCause: rootCause,
        verified: verified,
      );
    }
    return result;
  }

  Future<ToolDispatchResult> _dispatchInner(String name, Map<String, dynamic> args) async {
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
        if (await bridge.isDeviceLocked()) {
          return const ToolDispatchResult(
            payload: {
              'ok': false,
              'status': 'DEVICE_LOCKED',
              'reason': 'Phone screen is locked — unlock your device to let JARVIS X operate external AI apps safely.',
            },
            statusBadge: 'Phone locked',
          );
        }
        final appKey = args['app_key']?.toString() ?? '';
        final rawPrompt = args['prompt']?.toString() ?? '';
        final latestProd = await bridge.getLatestProduct();
        final prodSummary = latestProd['ok'] == true
            ? '${latestProd['title']} (${latestProd['price'] ?? ''} ${latestProd['currency'] ?? ''})'.trim()
            : null;
        final spec = (promptEngine != null && args['skip_customize'] != true && rawPrompt.length < 220)
            ? promptEngine!.customizePrompt(
                rawInstruction: rawPrompt,
                taskType: args['task_type']?.toString() ?? 'research',
                targetTool: appKey,
                productSummary: prodSummary,
                hasRealProductPhoto: latestProd['local_image_filename']?.toString().isNotEmpty == true,
                storefrontUrl: business.storefrontUrl,
                evolutionWarning: evolution?.metrics['send_prompt_to_ai_app:$appKey']?.lastRootCause,
              )
            : null;
        final finalPrompt = spec?.customizedPrompt ?? rawPrompt;
        final res = await bridge.sendPromptToPhoneAiApp(appKey: appKey, prompt: finalPrompt);
        final status = res['status']?.toString() ?? '';
        final capturedText = res['captured_response']?.toString() ?? '';
        final eval = (spec != null && status == 'RESPONSE_CAPTURED' && capturedText.isNotEmpty)
            ? promptEngine!.evaluateOutput(
                output: capturedText,
                promptSpec: spec,
                productTitle: latestProd['title']?.toString() ?? '',
              )
            : null;
        await bridge.insertAuditLog('ai_to_ai.$appKey', 'phone_native_bridge', status);
        return ToolDispatchResult(
          payload: {
            ...res,
            if (spec != null) 'customized_prompt': spec.customizedPrompt,
            if (eval != null) 'quality_evaluation': eval.toJson(),
          },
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
          promptEngine: promptEngine,
          evolution: evolution,
          supervisor: supervisor,
          usePromptRefiner: true,
        );
        return ToolDispatchResult(
          payload: {
            'ok': wf.stage != DelegationStage.failed,
            'workflow_id': wf.id,
            'stage': wf.stage.name,
            'quality_score': wf.qualityScore,
            'refiner_used': wf.refinerUsed,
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

      case 'send_sms_draft':
        return _handleSmsDraft(args);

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
        final extraMedia = (args['extra_media_filenames'] as List?)
                ?.map((e) => e.toString())
                .where((e) => e.trim().isNotEmpty)
                .toList() ??
            const <String>[];
        final res = await bridge.launchCapCutWorkflow(
          brief: args['brief']?.toString() ?? '',
          videoFilename: args['video_filename']?.toString(),
          extraMediaFilenames: extraMedia,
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
          final note = res['reason']?.toString() ?? 'Verified export';
          await scheduler.completeExternalWorkflows(sinceMs, note);
          await delegation.completeExportSteps(sinceMs, note);
        }
        return ToolDispatchResult(
          payload: res,
          statusBadge: verified ? 'Export verified' : 'No export yet',
        );

      case 'retry_task':
        final taskId = args['task_id']?.toString() ?? '';
        final retried = await scheduler.retryTask(taskId);
        return ToolDispatchResult(
          payload: {
            'ok': retried,
            'reason': retried
                ? 'Queued retry for task $taskId.'
                : 'No automatic recovery handler registered for task $taskId.',
          },
          statusBadge: retried ? 'Retrying' : null,
        );

      case 'cancel_ai_session':
        await bridge.cancelPhoneAiSession();
        return const ToolDispatchResult(
          payload: {'ok': true, 'reason': 'Cancelled active phone-native AI session.'},
          statusBadge: 'Cancelled',
        );

      case 'detect_dialogs_and_errors':
        return ToolDispatchResult(payload: await bridge.detectScreenDialogs());

      case 'generate_social_content_pack':
        final latest = business.lastAudit;
        final sampled = (latest?['sampled_products'] as List?)?.whereType<Map>().toList() ?? [];
        final pack = DelegationEngine.buildOrganicContentPack(
          sampledProducts: sampled,
          objective: args['objective']?.toString() ?? 'Grow organic US/UK buyers for GRACE OF LORD',
        );
        return ToolDispatchResult(
          payload: {
            'ok': true,
            'content_pack': pack,
            'used_real_products': sampled.isNotEmpty,
            'reason': pack,
          },
          statusBadge: sampled.isNotEmpty ? 'Content pack ready' : 'Template ready',
        );

      case 'pc_status':
        final res = await bridge.pcCommand(action: 'system_status');
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'PC online' : 'PC offline',
        );

      case 'pc_open_url':
        final res = await bridge.pcCommand(
          action: 'open_url',
          args: {'url': args['url']?.toString() ?? ''},
        );
        return ToolDispatchResult(payload: res, statusBadge: res['ok'] == true ? 'Opened on PC' : null);

      case 'pc_open_app':
        final res = await bridge.pcCommand(
          action: 'open_app',
          args: {'app': args['app']?.toString() ?? ''},
        );
        return ToolDispatchResult(payload: res, statusBadge: res['ok'] == true ? 'PC app launched' : null);

      case 'pc_list_files':
        return ToolDispatchResult(
          payload: await bridge.pcCommand(
            action: 'list_files',
            args: {'path': args['path']?.toString() ?? ''},
          ),
        );

      case 'pc_read_file':
        return ToolDispatchResult(
          payload: await bridge.pcCommand(
            action: 'read_text_file',
            args: {'path': args['path']?.toString() ?? ''},
          ),
        );

      case 'pc_write_file':
        return ToolDispatchResult(
          payload: await bridge.pcCommand(
            action: 'write_text_file',
            args: {
              'path': args['path']?.toString() ?? '',
              'content': args['content']?.toString() ?? '',
            },
          ),
          statusBadge: 'PC file saved',
        );

      case 'pc_summarize_document':
        return ToolDispatchResult(
          payload: await bridge.pcCommand(
            action: 'summarize_document',
            args: {'path': args['path']?.toString() ?? ''},
          ),
        );

      case 'pc_run_workflow':
        List<dynamic> parsedSteps = [];
        try {
          final decoded = jsonDecode(args['steps_json']?.toString() ?? '[]');
          if (decoded is List) parsedSteps = decoded;
        } catch (_) {}
        final res = await bridge.pcCommand(
          action: 'run_workflow',
          args: {'steps': parsedSteps},
        );
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'PC workflow done' : 'PC workflow partial',
        );

      case 'run_self_diagnosis':
        final evo = evolution;
        if (evo == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'EvolutionEngine unavailable.'},
          );
        }
        final perms = await bridge.getPermissionsSnapshot();
        final aiApps = await bridge.listAppCapabilities();
        final proposals = evo.diagnose(
          tasks: scheduler.tasks,
          permissions: perms,
          aiApps: aiApps,
        );
        return ToolDispatchResult(
          payload: {
            ...evo.summaryMap(),
            'proposals': proposals.map((p) => p.toJson()).toList(),
            'reason':
                'Diagnosis complete: ${evo.totalRuns} run(s), ${(evo.overallSuccessRate * 100).toStringAsFixed(0)}% success rate, ${proposals.length} proposal(s).',
          },
          statusBadge: proposals.isEmpty ? 'Healthy' : '${proposals.length} proposals',
        );

      case 'create_evolution_checkpoint':
        final evo = evolution;
        if (evo == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'EvolutionEngine unavailable.'},
          );
        }
        final cp = await evo.createCheckpoint(args['label']?.toString() ?? 'Manual checkpoint');
        return ToolDispatchResult(
          payload: {'ok': true, 'checkpoint': cp.toJson(), 'reason': 'Saved evolution checkpoint "${cp.label}".'},
          statusBadge: 'Checkpoint saved',
        );

      case 'compare_evolution_checkpoint':
        final evo = evolution;
        if (evo == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'EvolutionEngine unavailable.'},
          );
        }
        final cmp = evo.compareWithCheckpoint(args['checkpoint_id']?.toString() ?? '');
        return ToolDispatchResult(
          payload: cmp,
          statusBadge: cmp['recommendation']?.toString(),
        );

      case 'rollback_evolution_checkpoint':
        final evo = evolution;
        if (evo == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'EvolutionEngine unavailable.'},
          );
        }
        final ok = await evo.rollbackToCheckpoint(args['checkpoint_id']?.toString() ?? '');
        return ToolDispatchResult(
          payload: {
            'ok': ok,
            'reason': ok ? 'Rolled back adaptive strategy weights safely.' : 'Checkpoint not found.',
          },
          statusBadge: ok ? 'Rolled back' : null,
        );

      case 'schedule_automation':
        final autoId = await bridge.upsertAutomation(
          id: _nextId('auto'),
          name: args['name']?.toString() ?? 'Scheduled task',
          triggerType: args['trigger_type']?.toString() ?? 'manual',
          command: args['command']?.toString() ?? '',
        );
        return ToolDispatchResult(
          payload: {'ok': true, 'id': autoId, 'reason': 'Saved automation "${args['name']}".'},
          statusBadge: 'Scheduled',
        );

      case 'list_automations':
        final rows = await bridge.listAutomations(limit: 30);
        return ToolDispatchResult(payload: {'ok': true, 'count': rows.length, 'automations': rows});

      case 'delete_automation':
        final removed = await bridge.deleteAutomation(args['id']?.toString() ?? '');
        return ToolDispatchResult(payload: {'ok': removed});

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

      case 'check_fourthwall_orders':
        final openRes = await bridge.openHttpsUrl(BusinessWorkspace.dashboardUrl);
        final auditRes = await business.runAudit();
        final diagnosis = business.diagnoseZeroOrders(auditRes);
        final screen = await bridge.inspectScreen();
        final elements = (screen['elements'] as List?)?.whereType<Map>().toList() ?? [];
        final combinedText = elements
            .map((e) => '${e['text'] ?? ''} ${e['content_desc'] ?? ''}'.trim())
            .where((s) => s.isNotEmpty)
            .join(' ')
            .toLowerCase();
        final looksSignedOut = combinedText.contains('sign in') ||
            combinedText.contains('log in') ||
            combinedText.contains('password');
        final hasOrderHint = !looksSignedOut &&
            (combinedText.contains('orders') ||
                combinedText.contains('analytics') ||
                combinedText.contains('revenue') ||
                combinedText.contains('visitors'));
        final summary = looksSignedOut
            ? 'Opened Fourthwall dashboard — sign in required before JARVIS X can read authorized order/visitor figures. Storefront check: ${auditRes['reason']}'
            : (hasOrderHint
                ? 'Opened Fourthwall dashboard (${elements.length} visible screen elements read). No numbers fabricated — inspect visible metrics directly or ask "What\'s happening?". Storefront check: ${auditRes['reason']}'
                : 'Opened Fourthwall dashboard in Chrome (${openRes['ok'] == true ? 'ready' : 'launch failed'}). Live orders require signed-in dashboard access. Storefront findings: ${diagnosis.join(' | ')}');
        return ToolDispatchResult(
          payload: {
            'ok': auditRes['ok'] == true || openRes['ok'] == true,
            'status': looksSignedOut
                ? 'AUTH_REQUIRED'
                : (hasOrderHint ? 'DASHBOARD_VISIBLE' : 'PUBLIC_AUDIT_ONLY'),
            'dashboard_opened': openRes['ok'] == true,
            'auth_required': looksSignedOut,
            'zero_order_diagnosis': diagnosis,
            'storefront_audit': auditRes,
            'reason': summary,
          },
          statusBadge: looksSignedOut ? 'Sign-in required' : 'Orders checked',
        );

      case 'continue_latest_workflow':
        final cont = await delegation.continueLatestWorkflow(
          promptEngine: promptEngine,
          evolution: evolution,
          supervisor: supervisor,
        );
        return ToolDispatchResult(
          payload: cont,
          statusBadge: cont['ok'] == true ? 'Continued' : 'Awaiting step',
        );

      case 'improve_latest_workflow':
        if (promptEngine == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'AdaptivePromptEngine unavailable.'},
          );
        }
        final wf = await delegation.improveLatestWorkflow(
          feedback: args['feedback']?.toString(),
          promptEngine: promptEngine!,
          evolution: evolution,
          supervisor: supervisor,
          fallbackStorefrontUrl: business.storefrontUrl,
        );
        return ToolDispatchResult(
          payload: {
            'ok': wf != null && wf.stage != DelegationStage.failed,
            'workflow_id': wf?.id,
            'quality_score': wf?.qualityScore ?? 0,
            'review_summary': wf?.reviewSummary ?? '',
            'reason': wf != null
                ? 'Improved "${wf.title}": ${wf.reviewSummary}'
                : 'Could not improve workflow.',
          },
          statusBadge: wf?.stage.label ?? 'Needs attention',
        );

      case 'customize_prompt':
        if (promptEngine == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'AdaptivePromptEngine unavailable.'},
          );
        }
        final prod = await bridge.getLatestProduct();
        final prodSummary = prod['ok'] == true
            ? '${prod['title']} (${prod['price'] ?? ''} ${prod['currency'] ?? ''})'.trim()
            : null;
        final spec = promptEngine!.customizePrompt(
          rawInstruction: args['instruction']?.toString() ?? '',
          taskType: args['task_type']?.toString() ?? 'general',
          targetTool: args['target_tool']?.toString() ?? 'muse',
          productSummary: prodSummary,
          hasRealProductPhoto: prod['local_image_filename']?.toString().isNotEmpty == true,
          storefrontUrl: business.storefrontUrl,
        );
        return ToolDispatchResult(
          payload: {'ok': true, ...spec.toJson(), 'reason': spec.strategySummary},
          statusBadge: 'Prompt tailored',
        );

      case 'record_user_preference':
        if (promptEngine == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'AdaptivePromptEngine unavailable.'},
          );
        }
        final note = args['note']?.toString() ?? '';
        final positive = args['positive'] != false;
        final changed = await promptEngine!.recordFeedback(note, positive: positive);
        return ToolDispatchResult(
          payload: {
            'ok': true,
            'updated_fields': changed,
            'reason': changed.isNotEmpty
                ? 'Saved preference (${changed.join(', ')}). You can edit or delete it anytime in Settings.'
                : 'Saved feedback note for future prompts. You can edit or delete it anytime in Settings.',
          },
          statusBadge: 'Preference saved',
        );

      case 'supervise_ai_task':
        if (supervisor == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'AiSupervisor unavailable.'},
          );
        }
        final apps = await bridge.discoverAiApps();
        final prod = await bridge.getLatestProduct();
        final prodSummary = prod['ok'] == true
            ? '${prod['title']} (${prod['price'] ?? ''} ${prod['currency'] ?? ''})'.trim()
            : null;
        final supRes = await supervisor!.superviseAiTask(
          goal: args['goal']?.toString() ?? '',
          taskType: args['task_type']?.toString() ?? 'research',
          primaryAppKey: args['primary_app_key']?.toString() ?? 'muse',
          discoveredApps: apps,
          productSummary: prodSummary,
          productTitle: prod['title']?.toString() ?? '',
          hasRealProductPhoto: prod['local_image_filename']?.toString().isNotEmpty == true,
          storefrontUrl: business.storefrontUrl,
          maxRounds: ((args['max_rounds'] as num?)?.toInt() ?? 3).clamp(1, 3),
        );
        return ToolDispatchResult(
          payload: {
            'ok': supRes.finalOutput.isNotEmpty,
            ...supRes.toJson(),
            'captured_response': supRes.finalOutput.isEmpty ? null : supRes.finalOutput,
            'reason': supRes.summary,
          },
          statusBadge: supRes.accepted ? 'Supervised OK' : 'Needs review',
        );

      case 'inspect_creative_export':
        if (supervisor == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'AiSupervisor unavailable.'},
          );
        }
        final sinceMs = (args['since_epoch_ms'] as num?)?.toInt() ??
            (DateTime.now().millisecondsSinceEpoch - 30 * 60 * 1000);
        final visionStatus = await bridge.getScreenVisionStatus();
        final aiCfg = await bridge.getAiConfig();
        final prod = await bridge.getLatestProduct();
        final inspectRes = await supervisor!.inspectCreativeExport(
          sinceEpochMs: sinceMs,
          expectedKind: args['expected_kind']?.toString() ?? 'any',
          productTitle: prod['title']?.toString() ?? '',
          visionActive: visionStatus.active,
          aiConfigured: aiCfg.configured,
        );
        if (inspectRes['verified'] == true) {
          final closed = await scheduler.completeExternalWorkflows(
            sinceMs,
            inspectRes['reason']?.toString() ?? 'Verified export.',
          );
          await delegation.completeExportSteps(
            sinceMs,
            inspectRes['reason']?.toString() ?? 'Verified export.',
          );
          inspectRes['closed_tasks'] = closed;
        }
        return ToolDispatchResult(
          payload: inspectRes,
          statusBadge: inspectRes['verified'] == true
              ? 'Export verified'
              : (inspectRes['status'] == 'EXPORT_REJECTED_DEFECTS'
                  ? 'Export rejected'
                  : 'No export yet'),
        );

      case 'get_supervisor_report':
        if (supervisor == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'AiSupervisor unavailable.'},
          );
        }
        final report = supervisor!.statusReport();
        return ToolDispatchResult(
          payload: {
            ...report,
            'reason':
                '${report['total_supervised_runs']} supervised run(s), ${report['accepted_runs']} accepted, '
                    '${(report['auto_continued_assumptions'] as List).length} auto-continued assumption(s).',
          },
          statusBadge: 'Supervisor report',
        );

      case 'run_chatgpt_antigravity_collab':
        if (collaboration == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'CollaborationEngine unavailable.'},
          );
        }
        final session = await collaboration!.runCollaboration(
          objective: args['objective']?.toString() ?? '',
          projectContext: args['project_context']?.toString() ?? '',
          errorsOrLogs: args['errors_or_logs']?.toString() ?? '',
          maxCycles: ((args['max_cycles'] as num?)?.toInt() ?? 3).clamp(1, 3),
        );
        return ToolDispatchResult(
          payload: {
            'ok': session.status == 'APPROVED' ||
                session.status == 'AWAITING_ANTIGRAVITY_RESULT',
            ...session.toJson(),
            'reason': session.summary,
          },
          statusBadge: switch (session.status) {
            'APPROVED' => 'Collab approved',
            'AWAITING_ANTIGRAVITY_RESULT' => 'Staged for PC',
            'BLOCKED' => 'Collab blocked',
            _ => 'Collab partial',
          },
        );

      case 'ask_chatgpt_review':
        final promptText = args['prompt']?.toString() ?? '';
        final res = await bridge.sendPromptToPhoneAiApp(
          appKey: 'chatgpt',
          prompt: promptText,
          timeoutMs: 28_000,
          allowWebFallback: false,
        );
        final status = res['status']?.toString() ?? '';
        return ToolDispatchResult(
          payload: res,
          statusBadge: status == 'RESPONSE_CAPTURED'
              ? 'ChatGPT replied'
              : (status == 'AUTH_OR_CHECK_REQUIRED'
                  ? 'Sign-in required'
                  : 'ChatGPT unavailable'),
        );

      case 'stage_antigravity_task':
        if (collaboration == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'CollaborationEngine unavailable.'},
          );
        }
        final stageRes = await collaboration!.stageLatestForAntigravity(
          prompt: args['prompt']?.toString() ?? '',
          objective: args['objective']?.toString() ?? 'Execute approved task in Antigravity',
        );
        return ToolDispatchResult(
          payload: stageRes,
          statusBadge: stageRes['ok'] == true ? 'Staged for PC' : 'PC unavailable',
        );

      case 'set_reminder':
        if (reminders == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'ReminderEngine unavailable.'},
          );
        }
        final delayMin = ((args['delay_minutes'] as num?)?.toInt() ?? 10).clamp(1, 43200);
        final cmd = args['command']?.toString() ?? '';
        final repeatMin = (args['repeat_interval_minutes'] as num?)?.toInt();
        final item = await reminders!.scheduleReminder(
          title: args['title']?.toString() ?? cmd,
          command: cmd,
          dueAtUtc: DateTime.now().toUtc().add(Duration(minutes: delayMin)),
          repeatIntervalMinutes: repeatMin != null && repeatMin >= 15 ? repeatMin : null,
        );
        return ToolDispatchResult(
          payload: {
            'ok': true,
            'reminder': item.toJson(),
            'reason': 'Scheduled reminder "${item.title}" in ${delayMin}m.',
          },
          statusBadge: 'Reminder set',
        );

      case 'list_reminders':
        if (reminders == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'ReminderEngine unavailable.'},
          );
        }
        final list = reminders!.items.map((r) => r.toJson()).toList();
        final pending = reminders!.pendingItems.length;
        return ToolDispatchResult(
          payload: {
            'ok': true,
            'count': list.length,
            'pending_count': pending,
            'reminders': list,
            'reason': list.isEmpty
                ? 'No reminders scheduled yet.'
                : '$pending pending reminder(s) out of ${list.length} total.',
          },
          statusBadge: 'Reminders',
        );

      case 'cancel_reminder':
        if (reminders == null) {
          return const ToolDispatchResult(
            payload: {'ok': false, 'reason': 'ReminderEngine unavailable.'},
          );
        }
        final cancelled = await reminders!.cancelReminder(args['id']?.toString() ?? '');
        return ToolDispatchResult(
          payload: {
            'ok': cancelled,
            'reason': cancelled ? 'Reminder cancelled.' : 'Reminder ID not found.',
          },
          statusBadge: cancelled ? 'Cancelled' : null,
        );

      case 'classify_app_approval':
        final classification = policy.classifyAppApprovalPrompt(
          appPackage: args['app_package']?.toString() ?? 'unknown',
          dialogText: args['dialog_text']?.toString() ?? '',
        );
        return ToolDispatchResult(
          payload: {
            'ok': true,
            ...classification.toJson(),
            'reason': '${classification.bucket}: ${classification.reason}',
          },
          statusBadge: classification.bucket == 'ROUTINE_SAFE'
              ? 'Routine OK'
              : 'User approval',
        );

      case 'open_social_post_workflow':
        final platform = args['platform']?.toString() ?? '';
        final caption = args['caption']?.toString() ?? '';
        final mediaName = args['media_filename']?.toString();
        final res = await bridge.launchSocialPostWorkflow(
          platform: platform,
          caption: caption,
          mediaFilename: mediaName,
        );
        await bridge.insertAuditLog('social.$platform', 'tool_registry', res['status']?.toString() ?? '');
        return ToolDispatchResult(
          payload: res,
          statusBadge: res['ok'] == true ? 'Ready to post' : 'Platform missing',
        );

      case 'list_media_assets':
        final assets = await bridge.listWorkspaceAssets();
        return ToolDispatchResult(
          payload: {
            'ok': true,
            'count': assets.length,
            'assets': assets,
            'reason': assets.isEmpty
                ? 'No user uploads or cached product images yet. Add photos/videos in Settings -> Media Library.'
                : '${assets.length} media asset(s) ready in workspace.',
          },
          statusBadge: 'Media library',
        );

      case 'plan_batch_video_campaign':
        final obj = args['objective']?.toString() ?? 'Create three GRACE OF LORD product videos';
        final count = ((args['video_count'] as num?)?.toInt() ?? 3).clamp(1, 5);
        final platform = args['platform']?.toString() ?? 'instagram';
        final wf = await delegation.runBatchVideoCampaign(
          objective: obj,
          videoCount: count,
          platform: platform,
          storefrontUrl: business.storefrontUrl,
          promptEngine: promptEngine,
        );
        return ToolDispatchResult(
          payload: {
            'ok': wf.stage != DelegationStage.failed,
            'workflow_id': wf.id,
            'stage': wf.stage.name,
            'step_count': wf.steps.length,
            'reason': '${wf.title}: ${wf.reviewSummary}',
          },
          statusBadge: wf.stage.label,
        );

      default:
        return ToolDispatchResult(payload: {'ok': false, 'reason': 'Unknown tool: $name'});
    }
  }

  String _formatCandidateList(List<Map> matches) {
    return matches.take(5).map((m) {
      final n = m['name']?.toString() ?? '?';
      final p = m['phone']?.toString() ?? '';
      final r = m['match_reason']?.toString() ?? '';
      final sc = m['score'];
      final tag = [if (r.isNotEmpty) r, if (sc != null) '$sc%'].join(' ');
      return '$n ($p)${tag.isNotEmpty ? ' [$tag]' : ''}';
    }).join(', ');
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
        return ToolDispatchResult(payload: {'ok': false, 'reason': 'No contact matched "$name" (including partial, alias, nickname, and phonetic search).'});
      }
      final ambiguous = lookup['ambiguous'] == true || matches.length > 1;
      final topScore = (matches.first['score'] as num?)?.toInt() ?? 100;
      if (ambiguous || topScore < 75) {
        return ToolDispatchResult(
          payload: {
            'ok': false,
            'status': 'AMBIGUOUS_CONTACT',
            'reason': 'Closest matches for "$name": ${_formatCandidateList(matches)}. Say the exact name to call.',
            'matches': matches,
          },
          statusBadge: 'Pick contact',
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
          payload: {'ok': false, 'reason': 'No contact matched "$name" (including partial, alias, nickname, and phonetic search).'},
        );
      }
      final ambiguous = lookup['ambiguous'] == true || matches.length > 1;
      final topScore = (matches.first['score'] as num?)?.toInt() ?? 100;
      if (ambiguous || topScore < 75) {
        return ToolDispatchResult(
          payload: {
            'ok': false,
            'status': 'AMBIGUOUS_CONTACT',
            'reason': 'Closest matches for "$name": ${_formatCandidateList(matches)}. Specify which person to message.',
            'matches': matches,
          },
          statusBadge: 'Pick contact',
        );
      }
      name = matches.first['name']?.toString().trim() ?? name;
      phone = matches.first['phone']?.toString() ?? '';
    }

    final autoAuthorized = policy.shouldAutoSendWhatsApp(name);
    if (!autoAuthorized) {
      final taskId = _nextId('task_wa');
      final approvalId = _nextId('appr');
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
    final deliveryState = res['delivery_state']?.toString() ??
        (res['verified_sent'] == true ? 'SENT_VERIFIED' : 'DRAFTED');
    final badge = switch (deliveryState) {
      'SENT_VERIFIED' => 'Verified sent',
      'HANDED_OFF' => 'Handed off',
      'FAILED_OR_BLOCKED' => 'Send blocked',
      _ => 'Draft ready',
    };
    return ToolDispatchResult(
      payload: res,
      statusBadge: badge,
    );
  }

  Future<ToolDispatchResult> _handleSmsDraft(Map<String, dynamic> args) async {
    var name = args['contact_name']?.toString().trim() ?? '';
    var phone = args['phone_number']?.toString().trim() ?? '';
    final message = args['message']?.toString().trim() ?? '';
    if (message.isEmpty) {
      return const ToolDispatchResult(
        payload: {'ok': false, 'reason': 'SMS message body is required.'},
      );
    }
    if (phone.isEmpty && name.isNotEmpty) {
      final lookup = await bridge.resolveContacts(name);
      if (lookup['ok'] != true) {
        return ToolDispatchResult(payload: lookup, statusBadge: 'Contacts needed');
      }
      final matches = (lookup['matches'] as List?)?.whereType<Map>().toList() ?? [];
      if (matches.isEmpty) {
        return ToolDispatchResult(
          payload: {'ok': false, 'reason': 'No contact matched "$name" (including partial, alias, nickname, and phonetic search).'},
        );
      }
      final ambiguous = lookup['ambiguous'] == true || matches.length > 1;
      final topScore = (matches.first['score'] as num?)?.toInt() ?? 100;
      if (ambiguous || topScore < 75) {
        return ToolDispatchResult(
          payload: {
            'ok': false,
            'status': 'AMBIGUOUS_CONTACT',
            'reason': 'Closest matches for "$name": ${_formatCandidateList(matches)}. Specify which person to text.',
            'matches': matches,
          },
          statusBadge: 'Pick contact',
        );
      }
      name = matches.first['name']?.toString().trim() ?? name;
      phone = matches.first['phone']?.toString() ?? '';
    }
    if (phone.isEmpty) {
      return const ToolDispatchResult(
        payload: {'ok': false, 'reason': 'Recipient contact or phone number is required for SMS.'},
      );
    }
    final res = await bridge.openSmsDraft(
      phoneNumber: phone,
      contactName: name.isEmpty ? phone : name,
      body: message,
    );
    return ToolDispatchResult(
      payload: res,
      statusBadge: res['ok'] == true ? 'Handed off (SMS)' : 'SMS unavailable',
    );
  }
}
