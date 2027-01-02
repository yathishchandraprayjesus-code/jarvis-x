import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_x_android/core/ai_supervisor.dart';
import 'package:jarvis_x_android/core/models.dart';
import 'package:jarvis_x_android/core/orchestrator.dart';
import 'package:jarvis_x_android/core/resource_scheduler.dart';
import 'package:jarvis_x_android/ui/jarvis_theme.dart';

import 'fake_bridge.dart';

void main() {
  late FakeJarvisBridge bridge;
  late AssistantOrchestrator orchestrator;

  setUp(() async {
    bridge = FakeJarvisBridge();
    orchestrator = AssistantOrchestrator(bridge: bridge);
    await orchestrator.initialize();
  });

  tearDown(() {
    orchestrator.dispose();
    bridge.dispose();
  });

  group('External creative workflow fidelity', () {
    test('Canva request launches real Canva and never substitutes internal generator', () async {
      await orchestrator.submitUserMessage('Create a product poster in Canva');

      expect(bridge.calls.any((c) => c.startsWith('canva:')), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Opened Canva');
      expect(orchestrator.messages.last.verifyExportSinceMs, isNotNull);
      expect(orchestrator.scheduler.activeTasks.length, 1);
      expect(orchestrator.scheduler.activeTasks.first.externalWorkflowTool, 'Canva');
    });

    test('Missing Canva reports unavailable instead of silently generating locally', () async {
      bridge.canvaInstalled = false;
      await orchestrator.submitUserMessage('కాన్వా లో పోస్టర్ చేయి');

      expect(bridge.calls.any((c) => c.startsWith('canva:')), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Canva unavailable');
      expect(orchestrator.messages.last.content, contains('will not substitute'));
    });

    test('Google Flow and CapCut route strictly to external workflows', () async {
      await orchestrator.submitUserMessage('Generate a clip in Google Flow');
      expect(bridge.calls.any((c) => c.startsWith('google_flow:')), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Opened Google Flow');

      await orchestrator.submitUserMessage('Edit my video in CapCut');
      expect(bridge.calls.any((c) => c.startsWith('capcut:')), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Opened CapCut');
    });
  });

  group('WhatsApp approval gate & Telugu contact handling', () {
    test('Non-trusted Telugu contact pauses for explicit user approval', () async {
      final result = await orchestrator.tools.dispatch('send_whatsapp_message', {
        'contact_name': 'రాము',
        'message': 'నమస్కారం, రేపు కలుద్దాం',
      });

      expect(bridge.calls.contains('resolveContacts:రాము'), isTrue);
      expect(bridge.calls.any((c) => c.startsWith('whatsapp:')), isFalse);
      expect(result.approval, isNotNull);
      expect(result.statusBadge, 'Needs approval');

      await orchestrator.resolveApproval(result.approval!, approved: true);
      expect(bridge.calls.contains('whatsapp:రాము:true'), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Verified sent');
    });

    test('Trusted contact executes without approval card', () async {
      await orchestrator.setTrustedContacts('రాము, Mom');
      final result = await orchestrator.tools.dispatch('send_whatsapp_message', {
        'contact_name': 'రాము',
        'message': 'Reached home',
      });

      expect(result.approval, isNull);
      expect(bridge.calls.contains('whatsapp:రాము:true'), isTrue);
      expect(result.statusBadge, 'Verified sent');
    });
  });

  group('Gemini multi-turn tool calling', () {
    test('Executes functionCall then returns final assistant response', () async {
      bridge.aiConfig = const AiConfigStatus(configured: true, mode: 'backend');
      await orchestrator.refreshStatus();

      var turn = 0;
      bridge.aiHandler = (model, contentsJson) {
        turn++;
        expect(model, 'gemini-3.5-flash-lite');
        if (turn == 1) {
          return {
            'ok': true,
            'raw_json': jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {
                        'functionCall': {
                          'name': 'fetch_product_details',
                          'args': {'url': 'https://shop.example/kurta'},
                        },
                      },
                    ],
                  },
                },
              ],
            }),
          };
        }
        return {
          'ok': true,
          'raw_json': jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'Loaded Cotton Kurta (1299 INR) with its real photo.'},
                  ],
                },
              },
            ],
          }),
        };
      };

      await orchestrator.submitUserMessage('Fetch my first product from https://shop.example/kurta');

      expect(turn, 2);
      expect(orchestrator.messages.last.statusBadge, 'Real product loaded');
      expect(orchestrator.messages.last.content, contains('Cotton Kurta'));
    });
  });

  group('ResourceScheduler concurrency & controls', () {
    test('Independent tasks run concurrently while SCREEN tasks serialize', () async {
      final scheduler = ResourceScheduler(bridge);
      final screenEvents = <String>[];
      final g1 = Completer<void>();

      await scheduler.submit(
        title: 'Screen A',
        assignedAgent: 'ui',
        exclusiveResource: DeviceResource.screen,
        work: (token, update) async {
          screenEvents.add('A_start');
          await g1.future;
          screenEvents.add('A_end');
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );
      await scheduler.submit(
        title: 'Screen B',
        assignedAgent: 'ui',
        exclusiveResource: DeviceResource.screen,
        work: (token, update) async {
          screenEvents.add('B_start');
          screenEvents.add('B_end');
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );

      final independentDone = Completer<void>();
      await scheduler.submit(
        title: 'Independent Fetch',
        assignedAgent: 'research',
        work: (token, update) async {
          independentDone.complete();
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );

      await independentDone.future.timeout(const Duration(seconds: 2));
      expect(screenEvents, ['A_start']);

      g1.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(screenEvents, ['A_start', 'A_end', 'B_start', 'B_end']);
      scheduler.dispose();
    });

    test('Pause, resume, and cancel update task state accurately', () async {
      final scheduler = ResourceScheduler(bridge);
      final entered = Completer<void>();
      final gate = Completer<void>();

      final task = await scheduler.submit(
        title: 'Long Job',
        assignedAgent: 'worker',
        work: (token, update) async {
          entered.complete();
          await token.checkpoint();
          await gate.future;
          await token.checkpoint();
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );

      await entered.future;
      await scheduler.pauseTask(task.id);
      expect(scheduler.tasks.firstWhere((t) => t.id == task.id).status, TaskStatus.paused);

      await scheduler.resumeTask(task.id);
      expect(scheduler.tasks.firstWhere((t) => t.id == task.id).status, TaskStatus.running);

      await scheduler.cancelTask(task.id);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(scheduler.tasks.firstWhere((t) => t.id == task.id).status, TaskStatus.cancelled);
      scheduler.dispose();
    });
  });

  group('Android 14 permission states', () {
    test('Displays partial media access and Accessibility re-toggle states accurately', () {
      const partial = PermissionItem(
        key: 'media',
        title: 'Photos & Videos',
        description: '',
        state: 'PARTIAL_GRANTED',
        dismissed: false,
      );
      const rebind = PermissionItem(
        key: 'accessibility',
        title: 'Device Control',
        description: '',
        state: 'ENABLED_NOT_BOUND',
        dismissed: false,
      );
      const deniedPerm = PermissionItem(
        key: 'microphone',
        title: 'Microphone',
        description: '',
        state: 'PERMANENTLY_DENIED',
        dismissed: false,
      );

      expect(partial.isPartial, isTrue);
      expect(partial.displayStatus, 'Partial');
      expect(rebind.isRebindNeeded, isTrue);
      expect(rebind.displayStatus, 'Re-toggle');
      expect(deniedPerm.isPermanentlyDenied, isTrue);
      expect(deniedPerm.displayStatus, 'Open Settings');
    });
  });

  group('Muse, Screen Vision, Authorization & stuck-task fixes', () {
    test('Muse opens native app when installed or falls back honestly to muse.ai', () async {
      await orchestrator.submitUserMessage('Open Muse');
      expect(bridge.calls.any((c) => c.startsWith('muse:')), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Opened muse.ai');

      bridge.museInstalled = true;
      await orchestrator.submitUserMessage('మ్యూజ్ తెరువు');
      expect(orchestrator.messages.last.statusBadge, 'Opened Muse app');
    });

    test('Active Screen Vision attaches live frame automatically for non-trivial queries', () async {
      bridge.aiConfig = const AiConfigStatus(configured: true, mode: 'backend');
      bridge.visionStatus = const ScreenVisionStatus(active: true, width: 720, height: 1600, detail: 'Active');
      await orchestrator.refreshStatus();

      await orchestrator.submitUserMessage('What is this?');
      expect(bridge.lastAttachScreenFrame, isTrue);

      await orchestrator.submitUserMessage('hi');
      expect(bridge.lastAttachScreenFrame, isFalse);
    });

    test('Export verification automatically closes waiting Canva task (no stuck task)', () async {
      await orchestrator.submitUserMessage('Open Canva for a poster');
      final waiting = orchestrator.scheduler.activeTasks;
      expect(waiting.length, 1);
      final startedMs = waiting.first.workflowStartedAtMs!;

      bridge.lastExportCount = 1;
      await orchestrator.verifyExportNow(startedMs);

      expect(orchestrator.scheduler.activeTasks, isEmpty);
      expect(orchestrator.scheduler.tasks.first.status, TaskStatus.completed);
    });

    test('AuthorizationPolicy matches partial Telugu/English trusted contacts and locks resolved approval cards', () async {
      await orchestrator.setTrustedContacts('Ramu, రాము');
      expect(orchestrator.policy.isTrustedContact('Ramu Anna'), isTrue);
      expect(orchestrator.policy.shouldAutoSendWhatsApp('రాము అన్న'), isTrue);

      await orchestrator.setMessagingPolicy(MessagingPolicy.alwaysAsk);
      final res = await orchestrator.tools.dispatch('send_whatsapp_message', {
        'contact_name': 'రాము',
        'message': 'హలో',
      });
      expect(res.approval, isNotNull);
      expect(orchestrator.scheduler.activeTasks.any((t) => t.id == res.approval!.taskId), isTrue);

      // Resolving twice must NOT send twice.
      await orchestrator.resolveApproval(res.approval!, approved: true);
      final countAfterFirst = bridge.calls.where((c) => c.startsWith('whatsapp:')).length;
      await orchestrator.resolveApproval(res.approval!, approved: true);
      final countAfterSecond = bridge.calls.where((c) => c.startsWith('whatsapp:')).length;
      expect(countAfterFirst, 1);
      expect(countAfterSecond, 1);
    });

    test('Mic button skips repeated OS prompt when permission state has not changed', () async {
      bridge.voiceStatus = const VoiceStatus(micGranted: false);
      bridge.permissionsSnapshot = const [
        PermissionItem(
          key: 'microphone',
          title: 'Microphone',
          description: '',
          state: 'DENIED_CAN_ASK',
          dismissed: false,
          settingsHint: 'App Info -> Permissions -> Microphone',
          canAutoPrompt: false,
        ),
      ];
      await orchestrator.refreshStatus();

      await orchestrator.handleMicButtonTap();
      expect(bridge.calls.contains('requestPermission:microphone'), isFalse);
      expect(orchestrator.messages.last.statusBadge, 'Mic needed');
    });

    test('Direct English/Telugu navigation, search, and media commands execute without confirmation', () async {
      await orchestrator.submitUserMessage('search weather Hyderabad');
      expect(bridge.calls.contains('search:weather Hyderabad'), isTrue);

      await orchestrator.submitUserMessage('play calm piano');
      expect(bridge.calls.contains('play:calm piano'), isTrue);

      await orchestrator.submitUserMessage('కిందకు స్క్రోల్ చెయ్యి');
      expect(orchestrator.messages.last.statusBadge, 'Scrolled');
    });
  });

  group('Phone-native AI-to-AI, GRACE OF LORD, Business & ProactiveMonitor', () {
    test('send_prompt_to_ai_app reports AUTH_OR_CHECK_REQUIRED honestly without fabricating replies', () async {
      final blocked = await orchestrator.tools.dispatch('send_prompt_to_ai_app', {
        'app_key': 'muse',
        'prompt': 'Suggest 3 US/UK organic concepts',
      });
      expect(bridge.calls.any((c) => c.startsWith('phoneAi:muse:')), isTrue);
      expect(blocked.statusBadge, 'Sign-in required');
      expect(blocked.payload['captured_response'], isNull);

      bridge.phoneAiResult = {
        'ok': true,
        'status': 'RESPONSE_CAPTURED',
        'captured_response': 'Observed real response from Muse screen.',
        'reason': 'Captured real response from Muse.',
      };
      final captured = await orchestrator.tools.dispatch('send_prompt_to_ai_app', {
        'app_key': 'muse',
        'prompt': 'Suggest 3 US/UK organic concepts',
      });
      expect(captured.statusBadge, 'Response captured');
      expect(captured.payload['captured_response'], 'Observed real response from Muse screen.');
    });

    test('discover_ai_apps syncs and returns installed capabilities', () async {
      final res = await orchestrator.tools.dispatch('discover_ai_apps', {});
      expect(res.payload['ok'], isTrue);
      expect(res.payload['count'], bridge.storedAiApps.length);
      expect(res.statusBadge, 'AI apps synced');
    });

    test('GRACE OF LORD marketing workflow captures AI response, avoids focus hijack, builds content pack, and closes on export verify', () async {
      await orchestrator.business.saveStorefrontUrl('https://graceoflord.fourthwall.com');
      expect(bridge.storedWebsiteMonitors.length, 1);

      bridge.phoneAiResult = {
        'ok': true,
        'status': 'RESPONSE_CAPTURED',
        'captured_response': 'Focus on minimal faith hoodies for UK commuters and US weekend wear.',
        'reason': 'Captured real response from Muse (12 words, brief).',
      };

      final wf = await orchestrator.delegation.runGraceOfLordMarketingWorkflow(
        storefrontUrl: orchestrator.business.storefrontUrl,
        objective: 'Reach organic US/UK buyers',
        includeVideo: true,
      );

      expect(bridge.calls.contains('phoneAi:muse:false'), isTrue);
      expect(bridge.storedOvernightQueues.length, 1);
      expect(wf.steps.length, 6);
      expect(wf.steps.firstWhere((s) => s.id == 'audit').verified, isTrue);
      expect(wf.steps.firstWhere((s) => s.id == 'discover').verified, isTrue);
      expect(wf.steps.firstWhere((s) => s.id == 'research').verified, isTrue);
      expect(wf.steps.firstWhere((s) => s.id == 'content_pack').verified, isTrue);
      expect(wf.contentPack, contains('minimal faith hoodies'));
      expect(wf.contentPack, contains('Faith Hoodie'));
      // Canva opened once; Google Flow staged cleanly without ripping focus away.
      expect(bridge.calls.where((c) => c.startsWith('google_flow:')).length, 0);
      expect(wf.steps.firstWhere((s) => s.id == 'design').status, 'WAITING_USER');
      expect(wf.steps.firstWhere((s) => s.id == 'video').status, 'WAITING_USER');
      expect(wf.stage.name, 'working');

      // Real export verification closes waiting creative steps in DelegationEngine.
      final closed = await orchestrator.delegation.completeExportSteps(
        DateTime.now().millisecondsSinceEpoch,
        'Verified export: grace_post.png',
      );
      expect(closed, greaterThanOrEqualTo(1));
      final updatedWf = orchestrator.delegation.workflows.firstWhere((w) => w.id == wf.id);
      expect(updatedWf.stage.name, 'completed');
    });

    test('BusinessWorkspace persists storefront URL, website monitor, and real audit context', () async {
      await orchestrator.business.saveStorefrontUrl('https://graceoflord.fourthwall.com');
      final res = await orchestrator.business.runAudit();

      expect(res['ok'], isTrue);
      expect(bridge.storedWebsiteMonitors.first['url'], 'https://graceoflord.fourthwall.com');
      final ctx = bridge.storedProjectContexts.firstWhere((p) => p['id'] == 'proj_grace_of_lord');
      expect(ctx['status'], 'ACTIVE');
      expect(ctx['summary'], contains('HTTP 200'));
    });

    test('Adobe Express, safe ACTION_DIAL handoff, and media controls dispatch properly', () async {
      await orchestrator.submitUserMessage('Create a banner in Adobe Express');
      expect(bridge.calls.any((c) => c.startsWith('adobe_express:')), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Opened Adobe Express');

      await orchestrator.submitUserMessage('Call రాము');
      expect(bridge.calls.contains('resolveContacts:రాము'), isTrue);
      expect(bridge.calls.contains('dial:+919876543210'), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Dialer opened');

      await orchestrator.submitUserMessage('pause music');
      expect(bridge.calls.contains('media:pause'), isTrue);
      await orchestrator.submitUserMessage('volume up');
      expect(bridge.calls.contains('media:volume_up'), isTrue);
    });

    test('Resolved approval IDs persist across orchestrator reload', () async {
      await orchestrator.setMessagingPolicy(MessagingPolicy.alwaysAsk);
      final res = await orchestrator.tools.dispatch('send_whatsapp_message', {
        'contact_name': 'రాము',
        'message': 'Test persistence',
      });
      final approval = res.approval!;
      await orchestrator.resolveApproval(approval, approved: true);
      expect(bridge.storedResolvedApprovalIds.contains(approval.id), isTrue);

      final reloaded = AssistantOrchestrator(bridge: bridge);
      await reloaded.initialize();
      final countBefore = bridge.calls.where((c) => c.startsWith('whatsapp:')).length;
      await reloaded.resolveApproval(approval, approved: true);
      final countAfter = bridge.calls.where((c) => c.startsWith('whatsapp:')).length;
      expect(countAfter, countBefore);
      reloaded.dispose();
    });

    test('Voice Call mode starts listening and ends cleanly on stop phrase', () async {
      await orchestrator.toggleVoiceCallMode();
      expect(orchestrator.voiceCallMode, isTrue);
      expect(bridge.calls.any((c) => c.startsWith('startListening:')), isTrue);

      await orchestrator.toggleVoiceCallMode();
      expect(orchestrator.voiceCallMode, isFalse);
      expect(bridge.calls.contains('cancelListening'), isTrue);
      expect(bridge.calls.contains('stopSpeaking'), isTrue);
    });

    test('ProactiveMonitor surfaces failed tasks, stuck tasks, rebind, Telugu TTS, and HTTP monitor alerts', () async {
      final oldTime = DateTime.now().toUtc().subtract(const Duration(minutes: 45)).toIso8601String();
      await bridge.upsertTask(
        const AssistantTask(
          id: 't_fail',
          title: 'Broken export',
          assignedAgent: 'creative_flow',
          status: TaskStatus.failed,
          errorMessage: 'Export missing',
        ),
      );
      await bridge.upsertTask(
        AssistantTask(
          id: 't_stuck',
          title: 'Pending Canva',
          assignedAgent: 'creative_canva',
          status: TaskStatus.waiting,
          stepLabel: 'Awaiting export',
          updatedAt: oldTime,
        ),
      );
      bridge.voiceStatus = const VoiceStatus(
        micGranted: true,
        recognizerAvailable: true,
        ttsReady: true,
        locale: 'te-IN',
        ttsTeluguStatus: 'MISSING_DATA',
      );
      bridge.storedWebsiteMonitors.add({
        'id': 'mon_1',
        'label': 'Storefront',
        'url': 'https://graceoflord.fourthwall.com',
        'last_status': 503,
      });

      await orchestrator.scheduler.loadPersisted();
      await orchestrator.refreshStatus();

      final ids = orchestrator.alerts.map((a) => a.id).toSet();
      expect(ids, contains('failed_tasks'));
      expect(ids, contains('stuck_t_stuck'));
      expect(ids, contains('perm_rebind_accessibility'));
      expect(ids, contains('telugu_tts'));
      expect(ids, contains('mon_mon_1'));
      expect(ids, isNot(contains('no_ai_key')));
    });
  });

  group('Hardened multitasking, recovery, dialogs & Windows PC Companion', () {
    test('Priority queue runs high before low and enforces maxConcurrent cap', () async {
      final scheduler = ResourceScheduler(bridge, maxConcurrent: 1);
      final order = <String>[];
      final hold = Completer<void>();

      await scheduler.submit(
        title: 'Blocker',
        assignedAgent: 'worker',
        work: (token, update) async {
          order.add('blocker');
          await hold.future;
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );
      await scheduler.submit(
        title: 'Low Job',
        assignedAgent: 'worker',
        priority: TaskPriority.low,
        work: (token, update) async {
          order.add('low');
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );
      await scheduler.submit(
        title: 'High Job',
        assignedAgent: 'worker',
        priority: TaskPriority.high,
        work: (token, update) async {
          order.add('high');
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );

      hold.complete();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(order, ['blocker', 'high', 'low']);
      scheduler.dispose();
    });

    test('Dependency DAG waits for prerequisite and isolates failure cleanly', () async {
      final scheduler = ResourceScheduler(bridge);
      final order = <String>[];

      final okDep = await scheduler.submit(
        title: 'Prereq OK',
        assignedAgent: 'worker',
        work: (token, update) async {
          order.add('dep_ok');
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );
      await scheduler.submit(
        title: 'Child OK',
        assignedAgent: 'worker',
        dependsOn: [okDep.id],
        work: (token, update) async {
          order.add('child_ok');
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );

      final failDep = await scheduler.submit(
        title: 'Prereq Fail',
        assignedAgent: 'worker',
        maxRetries: 0,
        work: (token, update) async => throw Exception('boom'),
      );
      final blockedChild = await scheduler.submit(
        title: 'Child Blocked',
        assignedAgent: 'worker',
        dependsOn: [failDep.id],
        work: (token, update) async {
          order.add('should_not_run');
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );

      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(order, ['dep_ok', 'child_ok']);
      expect(scheduler.tasks.firstWhere((t) => t.id == blockedChild.id).status, TaskStatus.failed);
      scheduler.dispose();
    });

    test('Transient error auto-retries and interrupted persisted tasks actually recover', () async {
      final scheduler = ResourceScheduler(bridge);
      var attempts = 0;
      final autoRetryTask = await scheduler.submit(
        title: 'Flaky Task',
        assignedAgent: 'worker',
        maxRetries: 1,
        work: (token, update) async {
          attempts++;
          if (attempts == 1) throw Exception('transient glitch');
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(attempts, 2);
      expect(scheduler.tasks.firstWhere((t) => t.id == autoRetryTask.id).status, TaskStatus.completed);
      scheduler.dispose();

      // Simulate restart with an in-flight persisted task having recoveryKey='discover_ai_apps'.
      bridge.storedTasks.add(
        const AssistantTask(
          id: 't_interrupted',
          title: 'Scan AI apps',
          status: TaskStatus.running,
          assignedAgent: 'orchestrator',
          recoveryKey: 'discover_ai_apps',
        ),
      );
      final reloaded = AssistantOrchestrator(bridge: bridge);
      await reloaded.initialize();
      final paused = reloaded.scheduler.tasks.firstWhere((t) => t.id == 't_interrupted');
      expect(paused.status, TaskStatus.paused);
      expect(reloaded.scheduler.canRetryTask(paused), isTrue);

      final restarted = await reloaded.scheduler.resumeTask('t_interrupted');
      expect(restarted, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(reloaded.scheduler.tasks.firstWhere((t) => t.id == 't_interrupted').status, TaskStatus.completed);
      reloaded.dispose();
    });

    test('Cancel on screen task propagates cancelPhoneAiSession, and PC/dialog/content tools work', () async {
      final hold = Completer<void>();
      final screenTask = await orchestrator.scheduler.submit(
        title: 'Ask Muse',
        assignedAgent: 'ai_to_ai',
        exclusiveResource: DeviceResource.screen,
        work: (token, update) async {
          await hold.future;
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );
      await orchestrator.scheduler.cancelTask(screenTask.id);
      hold.complete();
      expect(bridge.calls.contains('cancelPhoneAiSession'), isTrue);

      await orchestrator.submitUserMessage('pc status');
      expect(bridge.calls.contains('pc:system_status'), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'PC online');

      await orchestrator.submitUserMessage('prepare social content pack');
      expect(orchestrator.messages.last.content, contains('GRACE OF LORD'));

      await orchestrator.submitUserMessage('check screen errors');
      expect(orchestrator.messages.last.statusBadge, 'Screen checked');
    });
  });

  group('EvolutionEngine, dedupe guard, permission auto-resume & automations', () {
    test('EvolutionEngine records real telemetry, ranks AI apps adaptively, persists checkpoints, and enforces guardrails', () async {
      // Simulate 2 failures on muse and 2 successes on canva.
      await orchestrator.evolution.recordToolRun(
        toolName: 'send_prompt_to_ai_app',
        appKey: 'muse',
        ok: false,
        durationMs: 12000,
        errorCode: 'AUTH_OR_CHECK_REQUIRED',
        rootCause: 'Sign-in screen shown',
      );
      await orchestrator.evolution.recordToolRun(
        toolName: 'send_prompt_to_ai_app',
        appKey: 'muse',
        ok: false,
        durationMs: 11000,
        errorCode: 'AUTH_OR_CHECK_REQUIRED',
        rootCause: 'Sign-in screen shown',
      );
      await orchestrator.evolution.recordToolRun(
        toolName: 'send_prompt_to_ai_app',
        appKey: 'canva',
        ok: true,
        durationMs: 1200,
        verified: true,
      );
      await orchestrator.evolution.recordToolRun(
        toolName: 'send_prompt_to_ai_app',
        appKey: 'canva',
        ok: true,
        durationMs: 1000,
        verified: true,
      );

      expect(orchestrator.evolution.totalRuns, 4);
      expect(orchestrator.evolution.overallSuccessRate, 0.5);
      expect(orchestrator.evolution.bestAlternativeAiApp('muse', bridge.storedAiApps), 'canva');

      final diag = await orchestrator.tools.dispatch('run_self_diagnosis', {});
      expect(diag.payload['ok'], isTrue);
      expect((diag.payload['proposals'] as List).isNotEmpty, isTrue);

      final cp = await orchestrator.evolution.createCheckpoint('Before tuning');
      await orchestrator.evolution.recordToolRun(
        toolName: 'open_app',
        ok: true,
        durationMs: 200,
      );
      await orchestrator.evolution.recordToolRun(
        toolName: 'open_app',
        ok: true,
        durationMs: 180,
      );
      await orchestrator.evolution.recordToolRun(
        toolName: 'open_app',
        ok: true,
        durationMs: 210,
      );
      final cmp = orchestrator.evolution.compareWithCheckpoint(cp.id);
      expect(cmp['recommendation'], 'KEEP');

      final rolledBack = await orchestrator.evolution.rollbackToCheckpoint(cp.id);
      expect(rolledBack, isTrue);

      // Verify persistence across orchestrator reload.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final reloaded = AssistantOrchestrator(bridge: bridge);
      await reloaded.initialize();
      expect(reloaded.evolution.totalRuns, 7);
      expect(reloaded.evolution.checkpoints.length, 1);
      expect(reloaded.evolution.toPromptContext(), contains('send_prompt_to_ai_app:muse'));
      reloaded.dispose();
    });

    test('Duplicate execution guard returns existing active task for same dedupeKey', () async {
      final hold = Completer<void>();
      final first = await orchestrator.scheduler.submit(
        title: 'Storefront Audit',
        assignedAgent: 'business',
        dedupeKey: 'audit_grace',
        work: (token, update) async {
          await hold.future;
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );
      final second = await orchestrator.scheduler.submit(
        title: 'Storefront Audit Duplicate',
        assignedAgent: 'business',
        dedupeKey: 'audit_grace',
        work: (token, update) async => const TaskExecutionOutcome(status: TaskStatus.completed),
      );
      expect(second.id, first.id);
      hold.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });

    test('Tasks waiting on a permission auto-resume when permissions_changed reports granted', () async {
      await orchestrator.scheduler.registerWaitingTask(
        id: 't_wait_perm',
        title: 'Scan AI apps after grant',
        assignedAgent: 'orchestrator',
        summary: 'Waiting for permission',
        stepLabel: 'Needs accessibility',
        waitingForPermission: 'accessibility',
        recoveryKey: 'discover_ai_apps',
      );
      bridge.eventController.add({
        'type': 'permissions_changed',
        'permissions': [
          {
            'key': 'accessibility',
            'title': 'Device Control',
            'description': 'A11y',
            'state': 'ENABLED_BOUND',
            'dismissed': false,
          },
        ],
      });
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(orchestrator.scheduler.tasks.firstWhere((t) => t.id == 't_wait_perm').status, TaskStatus.completed);
    });

    test('schedule_automation, list_automations, and delete_automation persist cleanly', () async {
      final created = await orchestrator.tools.dispatch('schedule_automation', {
        'name': 'Daily GRACE check',
        'trigger_type': 'on_resume',
        'command': 'pc status',
      });
      expect(created.statusBadge, 'Scheduled');
      final autoId = created.payload['id'].toString();

      final listed = await orchestrator.tools.dispatch('list_automations', {});
      expect(listed.payload['count'], 1);

      final deleted = await orchestrator.tools.dispatch('delete_automation', {'id': autoId});
      expect(deleted.payload['ok'], isTrue);
    });

    test('Three independent tasks run truly concurrently with barrier proof while SCREEN tasks serialize', () async {
      final scheduler = ResourceScheduler(bridge, maxConcurrent: 4);
      final allEntered = Completer<void>();
      final s1Entered = Completer<void>();
      final release = Completer<void>();
      final entered = <String>[];
      final screenEvents = <String>[];
      final screenHold = Completer<void>();

      Future<TaskExecutionOutcome> barrierJob(String name) async {
        entered.add(name);
        if (entered.length == 3 && !allEntered.isCompleted) {
          allEntered.complete();
        }
        await release.future;
        return const TaskExecutionOutcome(status: TaskStatus.completed);
      }

      await scheduler.submit(
        title: 'Task 1',
        assignedAgent: 'worker_1',
        work: (_, _) => barrierJob('t1'),
      );
      await scheduler.submit(
        title: 'Task 2',
        assignedAgent: 'worker_2',
        work: (_, _) => barrierJob('t2'),
      );
      await scheduler.submit(
        title: 'Task 3',
        assignedAgent: 'worker_3',
        work: (_, _) => barrierJob('t3'),
      );
      await scheduler.submit(
        title: 'Screen Lock 1',
        assignedAgent: 'ui',
        exclusiveResource: DeviceResource.screen,
        work: (_, _) async {
          screenEvents.add('s1_start');
          if (!s1Entered.isCompleted) s1Entered.complete();
          await screenHold.future;
          screenEvents.add('s1_end');
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );
      await scheduler.submit(
        title: 'Screen Lock 2',
        assignedAgent: 'ui',
        exclusiveResource: DeviceResource.screen,
        work: (_, _) async {
          screenEvents.add('s2_start');
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );

      // Wait for all 3 independent tasks AND Screen Lock 1 to hold all 4 slots simultaneously.
      await Future.wait([
        allEntered.future,
        s1Entered.future,
      ]).timeout(const Duration(seconds: 2));
      expect(entered.toSet(), {'t1', 't2', 't3'});
      expect(screenEvents, ['s1_start']);

      release.complete();
      screenHold.complete();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(screenEvents, ['s1_start', 's1_end', 's2_start']);
      scheduler.dispose();
    });

    test('Direct English/Telugu dialer commands and run automations work without recursion or _busy deadlock', () async {
      await orchestrator.submitUserMessage('dialer');
      expect(bridge.calls.contains('openApp:dialer'), isTrue);

      await orchestrator.submitUserMessage('డయలర్');
      expect(bridge.calls.where((c) => c == 'openApp:dialer').length, 2);

      final createdActive = await orchestrator.tools.dispatch('schedule_automation', {
        'name': 'PC check',
        'trigger_type': 'manual',
        'command': 'pc status',
      });
      final activeId = createdActive.payload['id'].toString();
      await orchestrator.tools.dispatch('schedule_automation', {
        'name': 'Recursive guard',
        'trigger_type': 'manual',
        'command': 'run automations',
      });
      await bridge.upsertAutomation(
        id: 'auto_inactive',
        name: 'Disabled check',
        triggerType: 'manual',
        command: 'open canva',
        isActive: false,
      );

      await orchestrator.submitUserMessage('run automations');
      expect(bridge.calls.contains('pc:system_status'), isTrue);
      expect(bridge.calls.contains('recordAutomationRun:$activeId'), isTrue);
      expect(bridge.calls.contains('recordAutomationRun:auto_inactive'), isFalse);
      expect(orchestrator.messages.last.statusBadge, 'Automations ran');
      expect(orchestrator.messages.last.content, contains('PC check'));
    });
  });

  group('Autonomous Operator, AdaptivePromptEngine & AI Chaining', () {
    test('BusinessWorkspace defaults to grace-of-lord-shop.fourthwall.com and diagnoses zero-order blockers', () {
      expect(orchestrator.business.storefrontUrl, 'https://grace-of-lord-shop.fourthwall.com');
      final gaps = orchestrator.business.diagnoseZeroOrders(bridge.storefrontAuditResult);
      expect(gaps, contains('Homepage meta description is short.'));
      final offlineGaps = orchestrator.business.diagnoseZeroOrders({'ok': false});
      expect(offlineGaps.first, contains('could not be verified'));
    });

    test('AdaptivePromptEngine customizes per tool, scores quality honestly, rejects fake-review/paid-ad text, and supports inspect/edit/delete', () async {
      final canvaPrompt = orchestrator.promptEngine.customizePrompt(
        rawInstruction: 'Start a campaign for our hoodie',
        taskType: 'image_design',
        targetTool: 'canva',
        productSummary: 'Faith Hoodie (45 USD)',
        hasRealProductPhoto: true,
      );
      expect(canvaPrompt.customizedPrompt, contains('Faith Hoodie (45 USD)'));
      expect(canvaPrompt.customizedPrompt, contains('ZERO BUDGET'));
      expect(canvaPrompt.customizedPrompt, contains('1080x1350'));
      expect(canvaPrompt.customizedPrompt, isNot(equals('Start a campaign for our hoodie')));

      final badEval = orchestrator.promptEngine.evaluateOutput(
        output: 'Buy followers and post fake reviews with \$50 paid ads budget.',
        promptSpec: canvaPrompt,
        productTitle: 'Faith Hoodie',
      );
      expect(badEval.needsImprovement, isTrue);
      expect(badEval.score, lessThan(40));

      final goodEval = orchestrator.promptEngine.evaluateOutput(
        output: '1. US/UK organic Reel hook for Faith Hoodie by GRACE OF LORD.\n2. Clean 9:16 daylight look.\n3. Pinterest pin idea.',
        promptSpec: canvaPrompt,
        productTitle: 'Faith Hoodie',
      );
      expect(goodEval.needsImprovement, isFalse);
      expect(goodEval.score, greaterThanOrEqualTo(65));

      final changed = await orchestrator.promptEngine.recordFeedback(
        'Keep replies concise and use minimal style in Adobe Express',
        positive: true,
      );
      expect(changed, contains('style=minimal'));
      expect(changed, contains('design_tool=adobe_express'));
      expect(orchestrator.promptEngine.observations.length, 1);

      final obsId = orchestrator.promptEngine.observations.first.id;
      await orchestrator.promptEngine.deleteObservation(obsId);
      expect(orchestrator.promptEngine.observations, isEmpty);
    });

    test('AI chaining runs ChatGPT prompt refiner before Muse and auto-retries weak Muse output', () async {
      // Save original list and add installed ChatGPT so refiner chain engages.
      bridge.storedAiApps.add({
        'app_key': 'chatgpt',
        'display_name': 'ChatGPT',
        'installed': true,
        'status': 'INSTALLED',
      });
      var museCalls = 0;
      bridge.phoneAiResult = {
        'ok': true,
        'status': 'RESPONSE_CAPTURED',
        'captured_response': 'Short weak reply',
        'reason': 'Captured brief output.',
      };
      // Override sendPromptToPhoneAiApp temporarily via bridge subclass? Keep FakeJarvisBridge clean:
      // just confirm ChatGPT runs before Muse and Muse triggers a second refinement pass.
      final wf = await orchestrator.delegation.runGraceOfLordMarketingWorkflow(
        storefrontUrl: orchestrator.business.storefrontUrl,
        objective: 'Start a campaign for our hoodie',
        includeVideo: true,
        promptEngine: orchestrator.promptEngine,
        evolution: orchestrator.evolution,
        usePromptRefiner: true,
      );
      museCalls = bridge.calls.where((c) => c == 'phoneAi:muse:false').length;
      final chatGptIdx = bridge.calls.indexOf('phoneAi:chatgpt:false');
      final firstMuseIdx = bridge.calls.indexOf('phoneAi:muse:false');
      expect(chatGptIdx, greaterThanOrEqualTo(0));
      expect(firstMuseIdx, greaterThan(chatGptIdx));
      expect(museCalls, 2); // initial + automatic quality-improvement pass
      expect(wf.qualityScore, lessThan(65));
      expect(wf.steps.firstWhere((s) => s.id == 'video').customizedPrompt, contains('9:16'));
      expect(wf.contentPack, contains('grace-of-lord-shop.fourthwall.com'));
    });

    test('Short autonomous commands route end-to-end without fabricated orders', () async {
      await orchestrator.submitUserMessage('Check orders');
      expect(bridge.calls.contains('openUrl:https://fourthwall.com/dashboard'), isTrue);
      expect(orchestrator.messages.last.content, contains('Live orders require signed-in dashboard access'));

      await orchestrator.submitUserMessage('Call me');
      expect(orchestrator.messages.last.statusBadge, 'Phone unset');

      await orchestrator.promptEngine.updatePreference('report_phone_number', '+919876543210');
      await orchestrator.submitUserMessage('Call me');
      expect(bridge.calls.contains('dial:+919876543210'), isTrue);

      await orchestrator.submitUserMessage('What\'s happening?');
      expect(orchestrator.messages.last.statusBadge, 'Live briefing');

      await orchestrator.submitUserMessage('Make it better: minimal bold typography');
      expect(orchestrator.promptEngine.preferredStyle, 'minimal');

      await orchestrator.submitUserMessage('Fix everything');
      expect(orchestrator.messages.last.statusBadge, 'Diagnosis done');

      await orchestrator.submitUserMessage('Create videos');
      expect(bridge.calls.any((c) => c.startsWith('google_flow:')), isTrue);
    });
  });

  group('AiSupervisor multi-round critique, failover, export gate & 5m silence policy', () {
    test('Critiques weak Muse round 1, sends corrective follow-up, and accepts improved round 2', () async {
      final seenPrompts = <String>[];
      var callNum = 0;
      bridge.phoneAiHandler = (appKey, prompt) {
        seenPrompts.add(prompt);
        callNum++;
        if (callNum == 1) {
          return {
            'ok': true,
            'status': 'RESPONSE_CAPTURED',
            'captured_response': 'Too short',
            'reason': 'Captured brief output.',
          };
        }
        return {
          'ok': true,
          'status': 'RESPONSE_CAPTURED',
          'captured_response':
              '1. US & UK organic Reel hook for Faith Hoodie by GRACE OF LORD showing real fabric texture.\n'
              '2. Pinterest pin sequence with clean minimal typography and zero paid ads.\n'
              '3. YouTube Shorts 9:16 story highlighting daily meaning and honest pricing.',
          'reason': 'Captured detailed output.',
        };
      };

      final res = await orchestrator.supervisor.superviseAiTask(
        goal: 'Create a professional campaign for our hoodie',
        taskType: 'research',
        primaryAppKey: 'muse',
        discoveredApps: bridge.storedAiApps,
        productSummary: 'Faith Hoodie (45 USD)',
        productTitle: 'Faith Hoodie',
        maxRounds: 3,
      );

      expect(res.accepted, isTrue);
      expect(res.finalAppKey, 'muse');
      expect(res.rounds.length, 2);
      expect(res.rounds.first.supervisorDecision, 'CRITIQUE_RETRY');
      expect(res.rounds.last.supervisorDecision, 'ACCEPTED');
      expect(seenPrompts[1], contains('SUPERVISOR CORRECTION'));
      expect(seenPrompts[1], contains('too short'));
    });

    test('Fails over immediately from auth-blocked Muse to installed ChatGPT with zero blind looping', () async {
      bridge.storedAiApps.add({
        'app_key': 'chatgpt',
        'display_name': 'ChatGPT',
        'installed': true,
        'status': 'INSTALLED',
      });
      bridge.phoneAiHandler = (appKey, prompt) {
        if (appKey == 'muse') {
          return {
            'ok': false,
            'status': 'AUTH_OR_CHECK_REQUIRED',
            'reason': 'Sign-in screen detected in Muse.',
          };
        }
        return {
          'ok': true,
          'status': 'RESPONSE_CAPTURED',
          'captured_response':
              '1. US & UK organic TikTok/Reel concept for Faith Hoodie by GRACE OF LORD.\n'
              '2. Pinterest aesthetic flat-lay with real garment photo.\n'
              '3. Zero-budget community engagement idea with no fake reviews.',
          'reason': 'Captured response from ChatGPT.',
        };
      };

      final res = await orchestrator.tools.dispatch('supervise_ai_task', {
        'goal': 'Create a professional campaign for our hoodie',
        'task_type': 'research',
        'primary_app_key': 'muse',
      });

      expect(res.statusBadge, 'Supervised OK');
      expect(res.payload['final_app_key'], 'chatgpt');
      expect(bridge.calls.where((c) => c == 'phoneAi:muse:false').length, 1);
      expect(bridge.calls.where((c) => c == 'phoneAi:chatgpt:false').length, 1);
    });

    test('Export quality gate rejects corrupt tiny stub and reports honest pixel-check limit for valid file', () async {
      bridge.scanExportsOverride = {
        'ok': true,
        'count': 1,
        'exports': [
          {'kind': 'image', 'name': 'broken.png', 'size_bytes': 240, 'mime_type': 'image/png'},
        ],
      };
      final rejected = await orchestrator.tools.dispatch('inspect_creative_export', {
        'expected_kind': 'image',
      });
      expect(rejected.statusBadge, 'Export rejected');
      expect(rejected.payload['verified'], isFalse);

      bridge.scanExportsOverride = {
        'ok': true,
        'count': 1,
        'exports': [
          {'kind': 'image', 'name': 'hoodie_ad.png', 'size_bytes': 85400, 'mime_type': 'image/png'},
        ],
      };
      final accepted = await orchestrator.tools.dispatch('inspect_creative_export', {
        'expected_kind': 'image',
      });
      expect(accepted.statusBadge, 'Export verified');
      expect(accepted.payload['verified'], isTrue);
      expect(accepted.payload['visual_inspection'], 'METADATA_ONLY_VISUAL_CHECK_UNAVAILABLE');
    });

    test('5-minute no-reply policy hard-blocks consequential categories and safely auto-continues routine choices', () async {
      for (final blocked in const ['spending', 'public_post', 'sensitive_message', 'bank_access', 'security_change']) {
        await expectLater(
          orchestrator.supervisor.scheduleNoReplyDecision(
            question: 'Proceed?',
            category: blocked,
            safeDefaultAction: 'none',
            assumptionNote: 'must fail',
            onProceed: () async {},
          ),
          throwsA(isA<StateError>()),
        );
      }

      var autoRan = false;
      final shortSup = AiSupervisor(
        bridge: bridge,
        promptEngine: orchestrator.promptEngine,
        noReplyTimeout: const Duration(milliseconds: 25),
      );
      await shortSup.scheduleNoReplyDecision(
        question: 'Use minimal style for draft?',
        category: 'routine_choice',
        safeDefaultAction: 'Applied minimal style',
        assumptionNote: 'User did not reply; used known minimal preference.',
        onProceed: () async {
          autoRan = true;
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(autoRan, isTrue);
      expect(shortSup.autoAssumptions.length, 1);
      expect(shortSup.autoAssumptions.first.resolvedBy, 'AUTO_NO_REPLY');

      var cancelledRan = false;
      await shortSup.scheduleNoReplyDecision(
        question: 'Pick Canva?',
        category: 'tool_selection',
        safeDefaultAction: 'Use Canva',
        assumptionNote: 'Default Canva',
        onProceed: () async {
          cancelledRan = true;
        },
      );
      await shortSup.resolvePendingByUser('Use Adobe Express');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(cancelledRan, isFalse);
      shortSup.dispose();
    });
  });

  group('ChatGPT <-> Antigravity Collaboration & Family Short Commands', () {
    test('Stops honestly when ChatGPT is unavailable or Antigravity result.md is pending', () async {
      bridge.phoneAiHandler = (_, _) => {
            'ok': false,
            'status': 'AUTH_OR_CHECK_REQUIRED',
            'reason': 'ChatGPT requires sign-in.',
          };
      final blocked = await orchestrator.collaboration.runCollaboration(
        objective: 'Fix scheduler retry edge case',
      );
      expect(blocked.status, 'BLOCKED');
      expect(blocked.cycles.first.antigravityStatus, 'SKIPPED');

      bridge.phoneAiHandler = (_, _) => {
            'ok': true,
            'status': 'RESPONSE_CAPTURED',
            'captured_response': 'Inspect ResourceScheduler.retryTask and add unit test.',
          };
      bridge.pcCommandHandler = (action, args) {
        if (action == 'stage_antigravity_task') {
          return {
            'ok': true,
            'status': 'STAGED_FOR_ANTIGRAVITY',
            'prompt_path': 'antigravity_bridge/t1/prompt.md',
          };
        }
        return {'ok': true, 'status': 'AWAITING_ANTIGRAVITY_RESULT', 'result': ''};
      };
      final awaiting = await orchestrator.collaboration.runCollaboration(
        objective: 'Fix scheduler retry edge case',
      );
      expect(awaiting.status, 'AWAITING_ANTIGRAVITY_RESULT');
      expect(awaiting.cycles.first.antigravityStagedPath, 'antigravity_bridge/t1/prompt.md');
    });

    test('Runs full 2-cycle ChatGPT -> Antigravity -> ChatGPT review loop until APPROVED', () async {
      var chatCalls = 0;
      bridge.phoneAiHandler = (appKey, prompt) {
        chatCalls++;
        if (chatCalls == 1) {
          return {
            'ok': true,
            'status': 'RESPONSE_CAPTURED',
            'captured_response': 'Step 1 prompt: add null check.',
          };
        }
        if (chatCalls == 2) {
          return {
            'ok': true,
            'status': 'RESPONSE_CAPTURED',
            'captured_response': 'Bug found: missing edge-case test. Add test for empty input.',
          };
        }
        if (chatCalls == 3) {
          return {
            'ok': true,
            'status': 'RESPONSE_CAPTURED',
            'captured_response': 'Step 2 prompt: add empty-input test.',
          };
        }
        return {
          'ok': true,
          'status': 'RESPONSE_CAPTURED',
          'captured_response': 'APPROVED — all tests and constraints verified.',
        };
      };
      bridge.pcCommandHandler = (action, args) {
        if (action == 'stage_antigravity_task') {
          return {
            'ok': true,
            'status': 'STAGED_FOR_ANTIGRAVITY',
            'prompt_path': 'antigravity_bridge/${args['task_id']}/prompt.md',
          };
        }
        return {
          'ok': true,
          'status': 'RESULT_AVAILABLE',
          'result': 'Applied edit; flutter test passed 43/43.',
        };
      };

      final res = await orchestrator.tools.dispatch('run_chatgpt_antigravity_collab', {
        'objective': 'Harden scheduler retry',
        'max_cycles': 3,
      });
      expect(res.statusBadge, 'Collab approved');
      expect((res.payload['cycles'] as List).length, 2);
      expect(chatCalls, 4);
    });

    test('Family Mom/Amma commands and short operator replies route accurately', () async {
      await orchestrator.submitUserMessage('Tell Mom I will be home in 5 minutes');
      expect(bridge.calls.contains('resolveContacts:Mom'), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Needs approval');

      await orchestrator.submitUserMessage('అమ్మకు చెప్పు 5 నిమిషాల్లో వస్తాను');
      expect(bridge.calls.contains('resolveContacts:అమ్మ'), isTrue);

      await orchestrator.submitUserMessage('Ask ChatGPT');
      expect(bridge.calls.any((c) => c.startsWith('phoneAi:chatgpt:')), isTrue);

      await orchestrator.submitUserMessage('Give it to Antigravity');
      expect(bridge.calls.contains('pc:stage_antigravity_task'), isTrue);

      await orchestrator.submitUserMessage('Check everything');
      expect(orchestrator.messages.last.statusBadge, 'Full check');

      await orchestrator.submitUserMessage('Fix it');
      expect(orchestrator.messages.last.statusBadge, isNotNull);

      await orchestrator.submitUserMessage('Make it professional');
      expect(orchestrator.promptEngine.observations.any((o) => o.value.contains('professional')), isTrue);
    });
  });

  group('ReminderEngine, Keyguard Lock Guard, Approval Classifier & Streetwear Brand', () {
    test('Natural reminder parsing, missed recovery, and locked-screen deferral work honestly', () async {
      await orchestrator.submitUserMessage('Remind me in 15 minutes to check orders');
      expect(orchestrator.messages.last.statusBadge, 'Reminder set');
      expect(orchestrator.reminders.pendingItems.length, 1);

      // Schedule a screen-interactive reminder already past due while phone is locked.
      bridge.deviceLocked = true;
      final lockedItem = await orchestrator.reminders.scheduleReminder(
        title: 'Open Canva',
        command: 'open canva',
        dueAtUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
      );
      await orchestrator.reminders.processDueReminders();
      final afterLocked = orchestrator.reminders.items.firstWhere((r) => r.id == lockedItem.id);
      expect(afterLocked.status, 'DEFERRED_LOCKED');

      // Unlock and verify missed-task recovery runs cleanly.
      bridge.deviceLocked = false;
      await orchestrator.reminders.processDueReminders();
      final recovered = orchestrator.reminders.items.firstWhere((r) => r.id == lockedItem.id);
      expect(recovered.status, 'MISSED_RECOVERED');

      // Non-screen reminder runs even while locked!
      bridge.deviceLocked = true;
      final bgItem = await orchestrator.reminders.scheduleReminder(
        title: 'PC check',
        command: 'pc status',
        dueAtUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 2)),
      );
      await orchestrator.reminders.processDueReminders();
      final bgDone = orchestrator.reminders.items.firstWhere((r) => r.id == bgItem.id);
      expect(bgDone.status, 'MISSED_RECOVERED');
      bridge.deviceLocked = false;
    });

    test('send_prompt_to_ai_app refuses to operate external UI while phone is locked', () async {
      bridge.deviceLocked = true;
      final res = await orchestrator.tools.dispatch('send_prompt_to_ai_app', {
        'app_key': 'muse',
        'prompt': 'Research hoodies',
      });
      expect(res.statusBadge, 'Phone locked');
      expect(res.payload['status'], 'DEVICE_LOCKED');
      expect(bridge.calls.any((c) => c.startsWith('phoneAi:')), isFalse);
      bridge.deviceLocked = false;
    });

    test('classify_app_approval allows routine prompts and protects OS/auth/financial/public/unknown dialogs', () async {
      final safe = await orchestrator.tools.dispatch('classify_app_approval', {
        'app_package': 'com.canva.editor',
        'dialog_text': 'Save draft',
      });
      expect(safe.payload['bucket'], 'ROUTINE_SAFE');

      for (final risky in const [
        'Allow JARVIS X to access your contacts?',
        'Enter 2FA verification code',
        'Confirm checkout payment \$29',
        'Publish post publicly now?',
        'Uninstall app and clear data',
        'Ambiguous custom dialog text',
      ]) {
        final cls = await orchestrator.tools.dispatch('classify_app_approval', {
          'app_package': 'com.example.app',
          'dialog_text': risky,
        });
        expect(cls.payload['bucket'], 'USER_APPROVAL_REQUIRED');
      }
    });

    test('AdaptivePromptEngine reflects premium Christian streetwear identity for GRACE OF LORD', () {
      final brief = orchestrator.promptEngine.customizePrompt(
        rawInstruction: 'Design a hoodie post',
        taskType: 'image_design',
        targetTool: 'canva',
        productSummary: 'Faith Hoodie (45 USD)',
      );
      expect(brief.customizedPrompt, contains('premium Christian streetwear'));
      expect(brief.customizedPrompt, contains('USA and UK Christian streetwear'));
    });
  });

  group('Audit recovery fixes: short replies, unshadowed resume & recognizerPackage', () {
    test('VoiceStatus parses recognizer_package accurately', () {
      final st = VoiceStatus.fromMap({
        'state': 'IDLE',
        'recognizer_available': true,
        'recognizer_package': 'com.google.android.googlequicksearchbox',
      });
      expect(st.recognizerAvailable, isTrue);
      expect(st.recognizerPackage, 'com.google.android.googlequicksearchbox');
    });

    test('Short replies "yes", "do it", and "no" resolve pending approvals honestly', () async {
      bridge.contactsResult = {
        'ok': true,
        'count': 1,
        'matches': [
          {'name': 'John Doe', 'phone': '+919999900001'},
        ],
      };
      await orchestrator.setMessagingPolicy(MessagingPolicy.alwaysAsk);
      await orchestrator.submitUserMessage('Tell Mom I am coming');
      expect(orchestrator.messages.last.approval, isNotNull);
      await orchestrator.submitUserMessage('no');
      expect(orchestrator.messages.last.statusBadge, 'Cancelled');

      await orchestrator.submitUserMessage('Tell Mom I reached');
      expect(orchestrator.messages.last.approval, isNotNull);
      await orchestrator.submitUserMessage('do it');
      expect(bridge.calls.any((c) => c.startsWith('whatsapp:')), isTrue);
    });

    test('Bare "resume" routes to media resume when no task or workflow is paused', () async {
      await orchestrator.submitUserMessage('resume');
      expect(bridge.calls.any((c) => c == 'media:resume'), isTrue);
    });
  });

  group('Master repair: theme, media, memories, batch video, social, dev diagnostics & contacts', () {
    test('Theme preset persists across orchestrator reload', () async {
      expect(orchestrator.themePreset, JarvisThemePreset.midnightTeal);
      await orchestrator.setThemePreset(JarvisThemePreset.graphiteGold);
      expect(orchestrator.themePreset, JarvisThemePreset.graphiteGold);

      final reloaded = AssistantOrchestrator(bridge: bridge);
      addTearDown(reloaded.dispose);
      await reloaded.initialize();
      expect(reloaded.themePreset, JarvisThemePreset.graphiteGold);
    });

    test('Media library pick and delete update mediaAssets state', () async {
      expect(orchestrator.mediaAssets, isEmpty);
      final addRes = await orchestrator.pickAndAddMedia();
      expect(addRes['ok'], isTrue);
      expect(orchestrator.mediaAssets.length, 1);
      expect(orchestrator.mediaAssets.first['name'], 'user_image_test.jpg');

      final deleted = await orchestrator.deleteMediaAsset('user_image_test.jpg');
      expect(deleted, isTrue);
      expect(orchestrator.mediaAssets, isEmpty);
    });

    test('User memory save and delete update memories state', () async {
      final id = await orchestrator.saveUserMemory('brand_tone', 'Calm, faith-forward, minimal');
      expect(id, isNotEmpty);
      expect(orchestrator.memories.any((m) => m['key_name'] == 'brand_tone'), isTrue);

      final deleted = await orchestrator.deleteUserMemory(id);
      expect(deleted, isTrue);
      expect(orchestrator.memories.any((m) => m['key_name'] == 'brand_tone'), isFalse);
    });

    test('Batch multi-video campaign decomposes steps and guards against duplicate active runs', () async {
      await orchestrator.submitUserMessage('Create three product videos, edit them, prepare captions and publish them');
      expect(orchestrator.delegation.workflows, hasLength(1));
      final wf = orchestrator.delegation.workflows.first;
      expect(wf.steps.map((s) => s.id), containsAll([
        'audit',
        'flow_video_1',
        'flow_video_2',
        'flow_video_3',
        'capcut_edit',
        'captions',
        'publish_instagram',
      ]));

      // Repeating identical active objective returns existing workflow without duplicating.
      final second = await orchestrator.delegation.runBatchVideoCampaign(
        objective: wf.objective,
        videoCount: 3,
        platform: 'instagram',
        storefrontUrl: orchestrator.business.storefrontUrl,
        promptEngine: orchestrator.promptEngine,
      );
      expect(second.id, wf.id);
      expect(orchestrator.delegation.workflows, hasLength(1));
    });

    test('open_social_post_workflow stages post honestly without claiming published', () async {
      await orchestrator.pickAndAddMedia();
      await orchestrator.submitUserMessage('post to instagram Crown Hoodie drop');
      expect(bridge.calls.any((c) => c == 'social:instagram:user_image_test.jpg'), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Ready to post');
      expect(orchestrator.messages.last.content, contains('Not marked published'));

      final direct = await orchestrator.tools.dispatch('open_social_post_workflow', {
        'platform': 'youtube',
        'caption': 'New drop',
      });
      expect(direct.payload['verified_published'], isFalse);
      expect(direct.payload['status'], 'OPENED_PLATFORM_AWAITING_PUBLISH');
    });

    test('"Fix the JARVIS X project" saves factual diagnostic packet without fabricating external chats', () async {
      await orchestrator.submitUserMessage('Fix the JARVIS X project');
      expect(bridge.storedMemories.containsKey('jarvis_dev_diagnostics'), isTrue);
      final text = orchestrator.messages.last.content;
      expect(text, contains('no fabricated Antigravity chat'));
      expect(text, contains('Permissions:'));
      expect(text, contains('Voice:'));
    });

    test('"Prepare Muse review" opens Muse with factual snapshot and never fakes a reply', () async {
      await orchestrator.submitUserMessage('Prepare Muse review');
      expect(bridge.calls.any((c) => c.startsWith('muse:')), isTrue);
      expect(orchestrator.messages.last.content, contains('No Muse response was fabricated'));
    });

    test('Ambiguous or low-confidence fuzzy contact search asks for choice with match scores', () async {
      bridge.contactsResult = {
        'ok': true,
        'ambiguous': true,
        'count': 2,
        'matches': [
          {'name': 'Rahul Kumar', 'phone': '+919999900011', 'score': 82, 'match_reason': 'token'},
          {'name': 'Raahul Varma', 'phone': '+919999900022', 'score': 76, 'match_reason': 'phonetic'},
        ],
      };
      final dial = await orchestrator.tools.dispatch('dial_contact', {'contact_name': 'Rahul'});
      expect(dial.payload['ok'], isFalse);
      expect(dial.payload['reason'].toString(), contains('Rahul Kumar'));
      expect(dial.payload['reason'].toString(), contains('phonetic'));
      expect(dial.payload['reason'].toString(), contains('82%'));

      final wa = await orchestrator.tools.dispatch('send_whatsapp_message', {
        'contact_name': 'Rahul',
        'message': 'Hi',
      });
      expect(wa.payload['ok'], isFalse);
      expect(wa.payload['reason'].toString(), contains('Raahul Varma'));
      expect(bridge.calls.any((c) => c.startsWith('whatsapp:')), isFalse);
    });

    test('open_capcut_workflow forwards extra_media_filenames accurately', () async {
      final res = await orchestrator.tools.dispatch('open_capcut_workflow', {
        'brief': 'Sequence 3 clips',
        'video_filename': 'clip1.mp4',
        'extra_media_filenames': ['clip2.mp4', 'clip3.mp4'],
      });
      expect(res.payload['ok'], isTrue);
      expect(res.payload['media_count'], 3);
    });
  });

  group('Ultimate master repair: IntentEngine, follow-up context, SMS handoff, multi-step, projects & timeout', () {
    test('Polite English & Tenglish commands execute real intents instead of canned Direct Mode text', () async {
      await orchestrator.submitUserMessage('Hey Jarvis, please open WhatsApp.');
      expect(bridge.calls.any((c) => c == 'openApp:WhatsApp'), isTrue);

      await orchestrator.submitUserMessage('Can you open Instagram please?');
      expect(bridge.calls.any((c) => c == 'openApp:Instagram'), isTrue);

      await orchestrator.submitUserMessage('Create a video for our Crown Hoodie');
      expect(bridge.calls.any((c) => c.startsWith('google_flow:')), isTrue);

      await orchestrator.submitUserMessage('Design a poster for our hoodie');
      expect(bridge.calls.any((c) => c.startsWith('canva:')), isTrue);

      await orchestrator.submitUserMessage('Launch a campaign for our Crown Hoodie');
      expect(orchestrator.delegation.workflows.any((w) => w.objective.contains('Crown Hoodie')), isTrue);

      await orchestrator.submitUserMessage('whatsapp open cheyi');
      expect(bridge.calls.where((c) => c == 'openApp:whatsapp').isNotEmpty, isTrue);

      await orchestrator.submitUserMessage('xyzzy blorpt');
      expect(orchestrator.messages.last.content, isNot(contains('I can directly run GRACE OF LORD marketing')));
      expect(orchestrator.messages.last.statusBadge, 'Clarify');
    });

    test('Follow-up context resolves "Message Mom" -> body reply and ambiguous contact number choice', () async {
      bridge.contactsResult = {
        'ok': true,
        'ambiguous': false,
        'count': 1,
        'matches': [
          {'name': 'Mom', 'phone': '+919999900001', 'score': 100, 'match_reason': 'family_alias'},
        ],
      };
      await orchestrator.setMessagingPolicy(MessagingPolicy.askUntrusted);
      await orchestrator.setTrustedContacts('Mom');
      await orchestrator.submitUserMessage('Message Mom');
      expect(orchestrator.messages.last.statusBadge, 'Message needed');
      expect(orchestrator.pendingInteraction, isNotNull);

      await orchestrator.submitUserMessage('I will be home in 5 minutes');
      expect(bridge.calls.any((c) => c.startsWith('whatsapp:Mom')), isTrue);
      expect(orchestrator.pendingInteraction, isNull);

      // Ambiguous call followed by numeric selection "2".
      bridge.contactsResult = {
        'ok': true,
        'ambiguous': true,
        'count': 2,
        'matches': [
          {'name': 'Rahul Kumar', 'phone': '+919999900011', 'score': 82, 'match_reason': 'token'},
          {'name': 'Raahul Varma', 'phone': '+919999900022', 'score': 76, 'match_reason': 'phonetic'},
        ],
      };
      await orchestrator.submitUserMessage('Call Rahul');
      expect(orchestrator.messages.last.statusBadge, 'Pick contact');
      await orchestrator.submitUserMessage('2');
      expect(bridge.calls.any((c) => c == 'dial:+919999900022'), isTrue);
      expect(orchestrator.pendingInteraction, isNull);
    });

    test('Send SMS hands off honestly with HANDED_OFF and never claims SENT_VERIFIED', () async {
      bridge.contactsResult = {
        'ok': true,
        'ambiguous': false,
        'count': 1,
        'matches': [
          {'name': 'Dad', 'phone': '+919999900009', 'score': 100, 'match_reason': 'family_alias'},
        ],
      };
      await orchestrator.submitUserMessage('Send SMS to Dad I reached');
      expect(bridge.calls.any((c) => c == 'sms:Dad:+919999900009'), isTrue);
      expect(orchestrator.messages.last.statusBadge, 'Handed off (SMS)');
    });

    test('Multi-step commands split safely while single messages containing "and" stay intact', () async {
      await orchestrator.submitUserMessage('Open Canva and check orders');
      expect(bridge.calls.any((c) => c.startsWith('canva:')), isTrue);
      expect(orchestrator.messages.last.statusBadge, contains('2 steps'));

      bridge.contactsResult = {
        'ok': true,
        'ambiguous': false,
        'count': 1,
        'matches': [
          {'name': 'Mom', 'phone': '+919999900001', 'score': 100, 'match_reason': 'family_alias'},
        ],
      };
      await orchestrator.setMessagingPolicy(MessagingPolicy.alwaysAsk);
      await orchestrator.submitUserMessage('Tell Mom I am coming and buy milk');
      expect(orchestrator.messages.last.approval?.description, contains('I am coming and buy milk'));
    });

    test('Natural memory, project, and error commands work end-to-end', () async {
      await orchestrator.submitUserMessage('Remember that launch time is Friday 6pm');
      expect(orchestrator.messages.last.statusBadge, 'Memory saved');

      await orchestrator.submitUserMessage('What do you remember?');
      expect(orchestrator.messages.last.content, contains('Friday 6pm'));

      await orchestrator.submitUserMessage('Forget launch time');
      expect(orchestrator.messages.last.statusBadge, 'Memory deleted');

      await orchestrator.submitUserMessage('Create project Autumn Drop');
      expect(orchestrator.activeProject.name, 'Autumn Drop');
      await orchestrator.submitUserMessage('List projects');
      expect(orchestrator.messages.last.content, contains('Autumn Drop'));
    });

    test('ResourceScheduler enforces hard per-job timeout and releases resource lock', () async {
      final stuck = await orchestrator.scheduler.submit(
        title: 'Hung job',
        assignedAgent: 'test',
        exclusiveResource: DeviceResource.network,
        maxRetries: 0,
        timeout: const Duration(milliseconds: 50),
        work: (token, update) async {
          await Future<void>.delayed(const Duration(seconds: 5));
          return const TaskExecutionOutcome(status: TaskStatus.completed);
        },
      );
      final nextRan = Completer<bool>();
      await orchestrator.scheduler.submit(
        title: 'Follow-up job',
        assignedAgent: 'test',
        exclusiveResource: DeviceResource.network,
        work: (token, update) async {
          nextRan.complete(true);
          return const TaskExecutionOutcome(status: TaskStatus.completed, summary: 'Ran after timeout');
        },
      );
      expect(await nextRan.future.timeout(const Duration(seconds: 2)), isTrue);
      final failed = orchestrator.scheduler.tasks.firstWhere((t) => t.id == stuck.id);
      expect(failed.status, TaskStatus.failed);
      expect(failed.errorMessage, contains('Timed out'));
    });

    test('Transient Gemini NETWORK_ERROR falls back to local IntentEngine and records lastErrorMessage', () async {
      bridge.aiConfig = const AiConfigStatus(configured: true, mode: 'backend', model: 'gemini-3.5-flash-lite');
      bridge.aiHandler = (_, _) => {
        'ok': false,
        'error_code': 'NETWORK_ERROR',
        'error_message': 'Could not reach AI service.',
      };
      final onlineOrch = AssistantOrchestrator(bridge: bridge);
      addTearDown(onlineOrch.dispose);
      await onlineOrch.initialize();

      await onlineOrch.submitUserMessage('Open Instagram');
      expect(bridge.calls.any((c) => c == 'openApp:Instagram'), isTrue);
      expect(onlineOrch.lastErrorMessage, contains('NETWORK_ERROR'));
      expect(onlineOrch.messages.last.content, contains('ran locally'));
    });

    test('Regression: "Open Instagram and WhatsApp", "whatsapp messages", and "Send Mom a message saying ..."', () async {
      await orchestrator.submitUserMessage('Open Instagram and WhatsApp');
      expect(bridge.calls.any((c) => c == 'openApp:Instagram'), isTrue);
      expect(bridge.calls.any((c) => c == 'openApp:WhatsApp'), isTrue);
      expect(orchestrator.messages.last.statusBadge, contains('2 steps'));

      bridge.calls.clear();
      await orchestrator.submitUserMessage('whatsapp messages');
      expect(bridge.calls.any((c) => c == 'openApp:whatsapp messages'), isTrue);
      expect(bridge.calls.any((c) => c.startsWith('resolveContacts:')), isFalse);

      bridge.contactsResult = {
        'ok': true,
        'ambiguous': false,
        'count': 1,
        'matches': [
          {'name': 'Mom', 'phone': '+919999900001', 'score': 100, 'match_reason': 'family_alias'},
        ],
      };
      await orchestrator.setMessagingPolicy(MessagingPolicy.alwaysAsk);
      await orchestrator.submitUserMessage('Send Mom a message saying happy birthday');
      expect(orchestrator.messages.last.approval?.description, contains('happy birthday'));
    });
  });
}
