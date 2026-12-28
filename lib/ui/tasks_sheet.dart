import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/orchestrator.dart';
import 'jarvis_theme.dart';

/// Compact live multitasking sheet showing concurrent tasks with pause,
/// resume, cancel, resource lock badge, and verification status.
class TasksSheet extends StatelessWidget {
  const TasksSheet({super.key, required this.orchestrator});

  final AssistantOrchestrator orchestrator;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: orchestrator,
      builder: (context, _) {
        final tasks = orchestrator.scheduler.tasks;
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
                      color: JarvisTheme.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  children: [
                    const Text(
                      'Tasks',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: JarvisTheme.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${orchestrator.scheduler.activeTasks.length} active',
                      style: const TextStyle(
                        fontSize: 13,
                        color: JarvisTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (tasks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Text(
                        'No tasks yet. Background and external app workflows appear here.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: JarvisTheme.textSecondary, fontSize: 14),
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.55,
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: tasks.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, idx) => _TaskCard(
                        task: tasks[idx],
                        orchestrator: orchestrator,
                      ),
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

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.task, required this.orchestrator});

  final AssistantTask task;
  final AssistantOrchestrator orchestrator;

  @override
  Widget build(BuildContext context) {
    final badgeColor = switch (task.status) {
      TaskStatus.completed => JarvisTheme.accent,
      TaskStatus.failed => JarvisTheme.danger,
      TaskStatus.paused || TaskStatus.waiting => JarvisTheme.warning,
      TaskStatus.cancelled => JarvisTheme.textSecondary,
      _ => JarvisTheme.thinking,
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: JarvisTheme.surfaceRaised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: JarvisTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  task.title,
                  style: const TextStyle(
                    color: JarvisTheme.textPrimary,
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
              style: const TextStyle(color: JarvisTheme.textSecondary, fontSize: 13),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (task.errorMessage.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              task.errorMessage,
              style: const TextStyle(color: JarvisTheme.danger, fontSize: 12),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (task.status.isActive) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: task.progress > 0 ? task.progress : null,
                minHeight: 3,
                backgroundColor: JarvisTheme.border,
                valueColor: AlwaysStoppedAnimation<Color>(badgeColor),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (task.resource != null)
                  Text(
                    'Uses ${task.resource!.name}',
                    style: const TextStyle(color: JarvisTheme.textSecondary, fontSize: 11),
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
                if (task.status == TaskStatus.paused)
                  TextButton(
                    onPressed: () => orchestrator.scheduler.resumeTask(task.id),
                    child: const Text('Resume', style: TextStyle(fontSize: 12)),
                  ),
                TextButton(
                  onPressed: () => orchestrator.scheduler.cancelTask(task.id),
                  style: TextButton.styleFrom(foregroundColor: JarvisTheme.danger),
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
