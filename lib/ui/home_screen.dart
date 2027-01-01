import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/orchestrator.dart';
import 'business_sheet.dart';
import 'jarvis_theme.dart';
import 'settings_sheet.dart';
import 'tasks_sheet.dart';
import 'voice_orb.dart';

/// Single clean, Muse-inspired conversational home screen.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.orchestrator});

  final AssistantOrchestrator orchestrator;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _textController = TextEditingController();
  final _scrollController = ScrollController();
  int _lastMessageCount = 0;

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _sendText() async {
    final value = _textController.text.trim();
    if (value.isEmpty) return;
    _textController.clear();
    await widget.orchestrator.submitUserMessage(value, fromVoice: false);
  }

  void _openTasks() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => TasksSheet(orchestrator: widget.orchestrator),
    );
  }

  void _openBusiness() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => BusinessSheet(orchestrator: widget.orchestrator),
    );
  }

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SettingsSheet(orchestrator: widget.orchestrator),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: widget.orchestrator.voice.phase != VoicePhase.listening,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          widget.orchestrator.handleMicButtonTap();
        }
      },
      child: ListenableBuilder(
        listenable: widget.orchestrator,
        builder: (context, _) {
          final o = widget.orchestrator;
          if (o.messages.length != _lastMessageCount) {
            _lastMessageCount = o.messages.length;
            _scrollToBottom();
          }
          final activeTasks = o.scheduler.activeTasks;
          final urgentAlert = o.alerts
              .where((a) => a.severity == 'error' || a.severity == 'warning')
              .firstOrNull;

          return Scaffold(
            body: SafeArea(
              child: Column(
                children: [
                  _HeaderBar(
                    vision: o.vision,
                    activeTaskCount: activeTasks.length + o.delegation.workflows.where((w) => w.stage.name == 'working').length,
                    onToggleVision: o.toggleScreenVision,
                    onOpenTasks: _openTasks,
                    onOpenBusiness: _openBusiness,
                    onOpenSettings: _openSettings,
                  ),
                  if (urgentAlert != null)
                    GestureDetector(
                      onTap: () {
                        if (urgentAlert.id == 'failed_tasks' ||
                            urgentAlert.id.startsWith('stuck_') ||
                            urgentAlert.id.startsWith('wf_fail_')) {
                          _openTasks();
                        } else if (urgentAlert.id.startsWith('mon_')) {
                          _openBusiness();
                        } else {
                          _openSettings();
                        }
                      },
                      child: Container(
                        margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: JarvisTheme.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: (urgentAlert.severity == 'error'
                                    ? JarvisTheme.danger
                                    : JarvisTheme.warning)
                                .withValues(alpha: 0.45),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 15,
                              color: urgentAlert.severity == 'error'
                                  ? JarvisTheme.danger
                                  : JarvisTheme.warning,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${urgentAlert.title} — ${urgentAlert.suggestedFix}',
                                style: const TextStyle(color: JarvisTheme.textSecondary, fontSize: 12),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (activeTasks.isNotEmpty)
                    _LiveTaskStrip(
                      task: activeTasks.first,
                      totalActive: activeTasks.length,
                      onTap: _openTasks,
                    ),
                  Expanded(
                    child: ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      itemCount: o.messages.length,
                      itemBuilder: (context, index) => _MessageBubble(
                        message: o.messages[index],
                        orchestrator: o,
                      ),
                    ),
                  ),
                  if (o.messages.length == 1 && o.messages.first.id == 'welcome' && !o.isBusy)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final prompt in const [
                              'Start a campaign',
                              'What\'s happening?',
                              'Check orders',
                              'Find customers',
                            ])
                              ActionChip(
                                label: Text(prompt, style: const TextStyle(fontSize: 12)),
                                backgroundColor: JarvisTheme.surface,
                                side: const BorderSide(color: JarvisTheme.border),
                                onPressed: () => o.submitUserMessage(prompt),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (o.voice.phase == VoicePhase.listening && o.voice.partialText.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          o.voice.partialText,
                          style: const TextStyle(
                            color: JarvisTheme.accent,
                            fontSize: 13,
                            fontStyle: FontStyle.italic,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  if (o.voice.phase == VoicePhase.speaking)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: TextButton.icon(
                        onPressed: o.stopSpeaking,
                        icon: const Icon(Icons.volume_off_rounded, size: 16),
                        label: const Text('Stop speaking', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  _InputBar(
                    controller: _textController,
                    voice: o.voice,
                    voiceCallMode: o.voiceCallMode,
                    busy: o.isBusy,
                    onSend: _sendText,
                    onMicTap: o.handleMicButtonTap,
                    onToggleVoiceCall: o.toggleVoiceCallMode,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _HeaderBar extends StatelessWidget {
  const _HeaderBar({
    required this.vision,
    required this.activeTaskCount,
    required this.onToggleVision,
    required this.onOpenTasks,
    required this.onOpenBusiness,
    required this.onOpenSettings,
  });

  final ScreenVisionStatus vision;
  final int activeTaskCount;
  final VoidCallback onToggleVision;
  final VoidCallback onOpenTasks;
  final VoidCallback onOpenBusiness;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 8, 8),
      child: Row(
        children: [
          const Text(
            'JARVIS X',
            style: TextStyle(
              color: JarvisTheme.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.6,
            ),
          ),
          const Spacer(),
          _StatusPill(
            icon: vision.active ? Icons.visibility_rounded : Icons.visibility_off_outlined,
            label: vision.active ? 'Viewing' : 'Vision',
            active: vision.active,
            onTap: onToggleVision,
          ),
          const SizedBox(width: 6),
          _StatusPill(
            icon: Icons.layers_outlined,
            label: activeTaskCount > 0 ? '$activeTaskCount' : 'Tasks',
            active: activeTaskCount > 0,
            onTap: onOpenTasks,
          ),
          IconButton(
            onPressed: onOpenBusiness,
            icon: const Icon(Icons.storefront_outlined, color: JarvisTheme.textSecondary, size: 21),
            tooltip: 'GRACE OF LORD Workspace',
          ),
          IconButton(
            onPressed: onOpenSettings,
            icon: const Icon(Icons.tune_rounded, color: JarvisTheme.textSecondary, size: 21),
            tooltip: 'Settings & Permissions',
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = active ? JarvisTheme.accent : JarvisTheme.textSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? JarvisTheme.accentSoft : JarvisTheme.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? JarvisTheme.accent.withValues(alpha: 0.4) : JarvisTheme.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveTaskStrip extends StatelessWidget {
  const _LiveTaskStrip({
    required this.task,
    required this.totalActive,
    required this.onTap,
  });

  final AssistantTask task;
  final int totalActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: JarvisTheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: JarvisTheme.border),
        ),
        child: Row(
          children: [
            if (task.status.isWorking)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: JarvisTheme.accent),
              )
            else
              Icon(
                task.status == TaskStatus.paused
                    ? Icons.pause_circle_outline_rounded
                    : Icons.hourglass_bottom_rounded,
                size: 16,
                color: JarvisTheme.warning,
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                totalActive > 1
                    ? '${task.title} (+${totalActive - 1} more)'
                    : task.title,
                style: const TextStyle(color: JarvisTheme.textPrimary, fontSize: 13),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: JarvisTheme.textSecondary, size: 18),
          ],
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.orchestrator,
  });

  final ChatMessage message;
  final AssistantOrchestrator orchestrator;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == 'user';
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * (isUser ? 0.78 : 0.88),
        ),
        padding: isUser
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 11)
            : const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        decoration: isUser
            ? BoxDecoration(
                color: JarvisTheme.userBubble,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: JarvisTheme.border),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isUser && message.statusBadge != null) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: JarvisTheme.surface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: JarvisTheme.border),
                ),
                child: Text(
                  message.statusBadge!,
                  style: const TextStyle(
                    color: JarvisTheme.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
            SelectableText(
              message.content,
              style: const TextStyle(
                color: JarvisTheme.textPrimary,
                fontSize: 15,
                height: 1.45,
              ),
            ),
            if (message.approval != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: JarvisTheme.surfaceRaised,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: (message.approvalDecision != null
                            ? JarvisTheme.border
                            : JarvisTheme.warning)
                        .withValues(alpha: 0.65),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message.approval!.title,
                      style: const TextStyle(
                        color: JarvisTheme.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      message.approval!.description,
                      style: const TextStyle(color: JarvisTheme.textSecondary, fontSize: 12),
                    ),
                    const SizedBox(height: 10),
                    if (message.approvalDecision != null)
                      Text(
                        message.approvalDecision == 'approved'
                            ? 'Approved — no further confirmation needed.'
                            : 'Cancelled.',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: message.approvalDecision == 'approved'
                              ? JarvisTheme.accent
                              : JarvisTheme.textSecondary,
                        ),
                      )
                    else
                      Row(
                        children: [
                          FilledButton(
                            onPressed: () => orchestrator.resolveApproval(
                              message.approval!,
                              approved: true,
                            ),
                            child: const Text('Approve'),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () => orchestrator.resolveApproval(
                              message.approval!,
                              approved: false,
                            ),
                            child: const Text('Cancel'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
            if (message.verifyExportSinceMs != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => orchestrator.verifyExportNow(message.verifyExportSinceMs!),
                icon: const Icon(Icons.verified_outlined, size: 16),
                label: const Text('Verify Export', style: TextStyle(fontSize: 12)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.voice,
    required this.voiceCallMode,
    required this.busy,
    required this.onSend,
    required this.onMicTap,
    required this.onToggleVoiceCall,
  });

  final TextEditingController controller;
  final VoiceStatus voice;
  final bool voiceCallMode;
  final bool busy;
  final VoidCallback onSend;
  final VoidCallback onMicTap;
  final VoidCallback onToggleVoiceCall;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
      decoration: const BoxDecoration(
        color: JarvisTheme.bg,
        border: Border(top: BorderSide(color: JarvisTheme.border, width: 0.7)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            onPressed: onToggleVoiceCall,
            icon: Icon(
              voiceCallMode ? Icons.call_end_rounded : Icons.call_outlined,
              size: 20,
              color: voiceCallMode ? JarvisTheme.danger : JarvisTheme.textSecondary,
            ),
            tooltip: voiceCallMode ? 'End voice call' : 'Continuous voice call',
          ),
          Expanded(
            child: TextField(
              controller: controller,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              style: const TextStyle(color: JarvisTheme.textPrimary, fontSize: 15),
              decoration: InputDecoration(
                hintText: voiceCallMode
                    ? 'Voice call active — say "stop" to end'
                    : (voice.phase == VoicePhase.listening
                        ? 'Listening (${voice.locale})...'
                        : 'Message in English or తెలుగు'),
                suffixIcon: IconButton(
                  onPressed: busy ? null : onSend,
                  icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                  color: JarvisTheme.accent,
                  tooltip: 'Send',
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          VoiceOrb(
            phase: voice.phase,
            level: voice.audioLevel,
            onTap: onMicTap,
            size: 46,
          ),
        ],
      ),
    );
  }
}
