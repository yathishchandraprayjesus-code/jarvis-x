import 'package:material_ui/material_ui.dart';

import '../core/delegation_engine.dart';
import '../core/models.dart';
import '../core/orchestrator.dart';
import 'jarvis_theme.dart';

/// Compact live multitasking sheet displaying delegated AI-to-AI workflow stages
/// (Planning, Delegating, Working, Reviewing, Completed, Failed) and individual tasks.
class TasksSheet extends StatefulWidget {
  const TasksSheet({super.key, required this.orchestrator});

  final AssistantOrchestrator orchestrator;

  @override
  State<TasksSheet> createState() => _TasksSheetState();
}

class _TasksSheetState extends State<TasksSheet> {
  String _filter = 'all'; // 'all' | 'history' | 'errors'

  @override
  Widget build(BuildContext context) {
    final pal = JarvisTheme.palette(context);
    final orchestrator = widget.orchestrator;
    return ListenableBuilder(
      listenable: orchestrator,
      builder: (context, _) {
        final allTasks = orchestrator.scheduler.tasks;
        final failedTasks = allTasks.where((t) => t.status == TaskStatus.failed).toList();
        final tasks = switch (_filter) {
          'history' => allTasks.where((t) => t.status.isTerminal).toList(),
          'errors' => failedTasks,
          _ => allTasks,
        };
        final workflows = _filter == 'all' ? orchestrator.delegation.workflows : const <DelegatedWorkflow>[];
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: pal.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Text(
                      'Tasks',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: pal.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${orchestrator.scheduler.activeTasks.length} active • up to ${orchestrator.scheduler.maxConcurrent} parallel',
                      style: TextStyle(
                        fontSize: 12,
                        color: pal.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final opt in [
                      ('all', 'All (${allTasks.length + orchestrator.delegation.workflows.length})'),
                      ('history', 'History (${allTasks.where((t) => t.status.isTerminal).length})'),
                      ('errors', 'Errors (${failedTasks.length + (orchestrator.lastErrorMessage.isNotEmpty ? 1 : 0)})'),
                    ])
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(opt.$2, style: const TextStyle(fontSize: 11)),
                        selected: _filter == opt.$1,
                        onSelected: (_) => setState(() => _filter = opt.$1),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (tasks.isEmpty && workflows.isEmpty && !(_filter == 'errors' && orchestrator.lastErrorMessage.isNotEmpty))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Text(
                        _filter == 'errors'
                            ? 'No recorded errors or failed tasks.'
                            : (_filter == 'history'
                                ? 'No completed or cancelled tasks yet.'
                                : 'No tasks yet. Background, AI-to-AI, and external app workflows appear here.'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: pal.textSecondary, fontSize: 14),
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.6,
                    ),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        if (_filter == 'errors' && orchestrator.lastErrorMessage.isNotEmpty) ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: pal.surfaceRaised,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: pal.danger.withValues(alpha: 0.4)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Last system error: ${orchestrator.lastErrorMessage}',
                                    style: TextStyle(fontSize: 12, color: pal.danger),
                                  ),
                                ),
                                TextButton(
                                  onPressed: orchestrator.clearLastError,
                                  child: const Text('Clear', style: TextStyle(fontSize: 12)),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (workflows.isNotEmpty) ...[
                          Text(
                            'Workflows',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: pal.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final wf in workflows)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _WorkflowCard(workflow: wf, orchestrator: orchestrator),
                            ),
                          const SizedBox(height: 8),
                        ],
                        if (tasks.isNotEmpty) ...[
                          Text(
                            _filter == 'history'
                                ? 'Task History'
                                : (_filter == 'errors' ? 'Failed Tasks' : 'Device Tasks'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: pal.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final t in tasks)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _TaskCard(task: t, orchestrator: orchestrator),
                            ),
                        ],
                        if (orchestrator.automations.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Automations',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: pal.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final a in orchestrator.automations)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '• ${a['name']} (${a['trigger_type']}): ${a['command']}',
                                style: TextStyle(color: pal.textSecondary, fontSize: 12),
                              ),
                            ),
                        ],
                        if (orchestrator.supervisor.history.isNotEmpty ||
                            orchestrator.supervisor.autoAssumptions.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            'Supervisor & Assumptions',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: pal.accent,
                            ),
                          ),
                          const SizedBox(height: 6),
                          for (final s in orchestrator.supervisor.history.take(3))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '• ${s.finalAppKey} (${s.finalScore}/100, ${s.rounds.length}r): ${s.summary}',
                                style: TextStyle(color: pal.textSecondary, fontSize: 11),
                              ),
                            ),
                          for (final d in orchestrator.supervisor.autoAssumptions.take(3))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '• Auto-continued (${d.category}): ${d.assumptionNote}',
                                style: TextStyle(color: pal.warning, fontSize: 11),
                              ),
                            ),
                        ],
                        if (orchestrator.collaboration.sessions.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            'ChatGPT ↔ Antigravity',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: pal.accent,
                            ),
                          ),
                          const SizedBox(height: 6),
                          for (final s in orchestrator.collaboration.sessions.take(3))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '• ${s.status} (${s.cycles.length}c): ${s.summary}',
                                style: TextStyle(color: pal.textSecondary, fontSize: 11),
                              ),
                            ),
                        ],
                        if (orchestrator.reminders.items.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            'Reminders',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: pal.accent,
                            ),
                          ),
                          const SizedBox(height: 6),
                          for (final r in orchestrator.reminders.items.take(4))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '• [${r.status}] ${r.title}${r.lastResult.isNotEmpty ? ' — ${r.lastResult}' : ''}',
                                      style: TextStyle(
                                        color: r.status == 'DEFERRED_LOCKED'
                                            ? pal.warning
                                            : pal.textSecondary,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                  if (r.isPending)
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      icon: Icon(Icons.close_rounded, size: 15, color: pal.textSecondary),
                                      tooltip: 'Cancel reminder',
                                      onPressed: () => orchestrator.reminders.cancelReminder(r.id),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _WorkflowCard extends StatelessWidget {
  const _WorkflowCard({required this.workflow, required this.orchestrator});

  final DelegatedWorkflow workflow;
  final AssistantOrchestrator orchestrator;

  @override
  Widget build(BuildContext context) {
    final pal = JarvisTheme.palette(context);
    final stageColor = switch (workflow.stage) {
      DelegationStage.completed => pal.accent,
      DelegationStage.failed => pal.danger,
      DelegationStage.reviewing => pal.thinking,
      _ => pal.warning,
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.surfaceRaised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: pal.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  workflow.title,
                  style: TextStyle(color: pal.textPrimary, fontSize: 15, fontWeight: FontWeight.w500),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: stageColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  workflow.stage.label,
                  style: TextStyle(color: stageColor, fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (workflow.reviewSummary.isNotEmpty || workflow.refinerUsed.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '${workflow.reviewSummary}'
              '${workflow.refinerUsed.isNotEmpty ? ' • Refined via ${workflow.refinerUsed}' : ''}',
              style: TextStyle(color: pal.textSecondary, fontSize: 12),
            ),
          ],
          const SizedBox(height: 8),
          for (final step in workflow.steps)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    step.verified
                        ? Icons.check_circle_rounded
                        : (step.status == 'FAILED' || step.status == 'CANCELLED'
                            ? Icons.error_outline_rounded
                            : Icons.schedule_rounded),
                    size: 14,
                    color: step.verified
                        ? pal.accent
                        : (step.status == 'FAILED' || step.status == 'CANCELLED'
                            ? pal.danger
                            : pal.warning),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${step.title}${step.outputSummary.isNotEmpty ? ' — ${step.outputSummary}' : ''}',
                      style: TextStyle(color: pal.textSecondary, fontSize: 11),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 4,
            children: [
              if (workflow.stage != DelegationStage.completed)
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    orchestrator.continueActiveWork();
                  },
                  child: const Text('Continue', style: TextStyle(fontSize: 12)),
                ),
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  orchestrator.improveLatestCampaign();
                },
                child: const Text('Improve', style: TextStyle(fontSize: 12)),
              ),
              if (workflow.stage != DelegationStage.completed)
                TextButton(
                  onPressed: () => orchestrator.delegation.retryWorkflow(
                    workflow.id,
                    promptEngine: orchestrator.promptEngine,
                    evolution: orchestrator.evolution,
                    supervisor: orchestrator.supervisor,
                  ),
                  child: const Text('Retry', style: TextStyle(fontSize: 12)),
                ),
              if (workflow.stage != DelegationStage.completed &&
                  workflow.stage != DelegationStage.failed)
                TextButton(
                  onPressed: () => orchestrator.delegation.cancelWorkflow(workflow.id),
                  style: TextButton.styleFrom(foregroundColor: pal.danger),
                  child: const Text('Cancel', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.task, required this.orchestrator});

  final AssistantTask task;
  final AssistantOrchestrator orchestrator;

  @override
  Widget build(BuildContext context) {
    final pal = JarvisTheme.palette(context);
    final badgeColor = switch (task.status) {
      TaskStatus.completed => pal.accent,
      TaskStatus.failed => pal.danger,
      TaskStatus.paused || TaskStatus.waiting => pal.warning,
      TaskStatus.cancelled => pal.textSecondary,
      _ => pal.thinking,
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.surfaceRaised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: pal.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  task.title,
                  style: TextStyle(
                    color: pal.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  task.status.name,
                  style: TextStyle(
                    color: badgeColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (task.stepLabel.isNotEmpty || task.summary.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              task.stepLabel.isNotEmpty ? task.stepLabel : task.summary,
              style: TextStyle(color: pal.textSecondary, fontSize: 13),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (task.errorMessage.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              task.errorMessage,
              style: TextStyle(color: pal.danger, fontSize: 12),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (task.priority == TaskPriority.high || task.dependsOn.isNotEmpty || task.retryCount > 0) ...[
            const SizedBox(height: 6),
            Text(
              [
                if (task.priority == TaskPriority.high) 'High priority',
                if (task.dependsOn.isNotEmpty) '${task.dependsOn.length} prerequisite(s)',
                if (task.retryCount > 0) 'Retries: ${task.retryCount}',
              ].join(' • '),
              style: TextStyle(color: pal.textSecondary, fontSize: 11),
            ),
          ],
          if (task.status.isActive || orchestrator.scheduler.canRetryTask(task)) ...[
            const SizedBox(height: 10),
            if (task.status.isActive)
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: task.progress > 0 ? task.progress : null,
                  minHeight: 3,
                  backgroundColor: pal.border,
                  valueColor: AlwaysStoppedAnimation<Color>(badgeColor),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (task.resource != null)
                  Text(
                    'Uses ${task.resource!.name}',
                    style: TextStyle(color: pal.textSecondary, fontSize: 11),
                  ),
                const Spacer(),
                if (task.workflowStartedAtMs != null && task.externalWorkflowTool != null)
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context);
                      orchestrator.verifyExportNow(task.workflowStartedAtMs!);
                    },
                    child: const Text('Verify Export', style: TextStyle(fontSize: 12)),
                  ),
                if (task.status == TaskStatus.running)
                  TextButton(
                    onPressed: () => orchestrator.scheduler.pauseTask(task.id),
                    child: const Text('Pause', style: TextStyle(fontSize: 12)),
                  ),
                if (task.status == TaskStatus.paused && !orchestrator.scheduler.canRetryTask(task))
                  Text(
                    'Re-run command',
                    style: TextStyle(fontSize: 11, color: pal.textSecondary),
                  ),
                if (orchestrator.scheduler.canRetryTask(task))
                  TextButton(
                    onPressed: () => orchestrator.scheduler.resumeTask(task.id),
                    child: Text(
                      task.status == TaskStatus.failed ? 'Retry' : 'Resume / Retry',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                if (task.status.isActive)
                  TextButton(
                    onPressed: () => orchestrator.scheduler.cancelTask(task.id),
                    style: TextButton.styleFrom(foregroundColor: pal.danger),
                    child: const Text('Cancel', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
