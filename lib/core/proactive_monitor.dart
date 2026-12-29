import 'models.dart';

class ProactiveAlert {
  const ProactiveAlert({
    required this.id,
    required this.title,
    required this.detail,
    required this.suggestedFix,
    required this.severity, // 'warning' | 'error' | 'info'
  });

  final String id;
  final String title;
  final String detail;
  final String suggestedFix;
  final String severity;
}

/// Evaluates live system state and surfaces concise actionable health alerts.
class ProactiveMonitor {
  const ProactiveMonitor._();

  static List<ProactiveAlert> evaluate({
    required List<AssistantTask> tasks,
    required List<PermissionItem> permissions,
    required VoiceStatus voice,
    required AiConfigStatus aiConfig,
    required List<Map<String, dynamic>> monitors,
    DateTime? now,
  }) {
    final alerts = <ProactiveAlert>[];
    final ts = now ?? DateTime.now().toUtc();

    final failed = tasks.where((t) => t.status == TaskStatus.failed).toList();
    if (failed.isNotEmpty) {
      alerts.add(
        ProactiveAlert(
          id: 'failed_tasks',
          title: '${failed.length} failed task(s)',
          detail: failed.first.errorMessage.isNotEmpty
              ? failed.first.errorMessage
              : failed.first.title,
          suggestedFix: 'Open Tasks to inspect or retry.',
          severity: 'error',
        ),
      );
    }

    for (final t in tasks) {
      if (t.status == TaskStatus.waiting || t.status == TaskStatus.paused) {
        final updated = DateTime.tryParse(t.updatedAt ?? '');
        if (updated != null && ts.difference(updated).inMinutes >= 30) {
          alerts.add(
            ProactiveAlert(
              id: 'stuck_${t.id}',
              title: 'Waiting over 30m: ${t.title}',
              detail: t.stepLabel.isNotEmpty ? t.stepLabel : t.status.name,
              suggestedFix: 'Verify export, resume, or cancel in Tasks.',
              severity: 'warning',
            ),
          );
          break;
        }
      }
    }

    for (final p in permissions) {
      if (p.isRebindNeeded) {
        alerts.add(
          ProactiveAlert(
            id: 'perm_rebind_${p.key}',
            title: '${p.title} needs re-toggle',
            detail: 'Enabled in Android Settings, not yet bound by OS.',
            suggestedFix: 'Toggle OFF and back ON in Accessibility.',
            severity: 'warning',
          ),
        );
      } else if (p.isPermanentlyDenied) {
        alerts.add(
          ProactiveAlert(
            id: 'perm_denied_${p.key}',
            title: '${p.title} blocked in Settings',
            detail: 'System dialog cannot re-appear automatically.',
            suggestedFix: p.settingsHint.isNotEmpty ? p.settingsHint : 'Open App Info.',
            severity: 'warning',
          ),
        );
      }
    }

    if (voice.locale == 'te-IN' &&
        voice.ttsReady &&
        voice.ttsTeluguStatus != 'AVAILABLE') {
      alerts.add(
        const ProactiveAlert(
          id: 'telugu_tts',
          title: 'Telugu voice pack missing',
          detail: 'Text-to-speech cannot speak Telugu cleanly yet.',
          suggestedFix: 'Install Telugu voice in Google Speech Services.',
          severity: 'info',
        ),
      );
    }

    for (final m in monitors) {
      final code = m['last_status'] as int?;
      if (code != null && code >= 400) {
        alerts.add(
          ProactiveAlert(
            id: 'mon_${m['id']}',
            title: '${m['label']} returned HTTP $code',
            detail: m['url']?.toString() ?? '',
            suggestedFix: 'Check storefront uptime or link.',
            severity: 'error',
          ),
        );
      }
    }

    if (!aiConfig.hasGeminiKey) {
      alerts.add(
        const ProactiveAlert(
          id: 'no_ai_key',
          title: 'Offline direct-command mode',
          detail: 'Add your Gemini key in Settings for full English & Telugu reasoning.',
          suggestedFix: 'Settings -> AI Connection.',
          severity: 'info',
        ),
      );
    }

    return alerts;
  }
}
