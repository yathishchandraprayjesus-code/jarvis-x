import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/orchestrator.dart';
import 'jarvis_theme.dart';

/// Compact single-sheet Settings, Authorization Policy & Permissions dashboard.
///
/// Shows Granted / Missing / Restricted counts clearly and never displays raw
/// stored API key characters.
class SettingsSheet extends StatefulWidget {
  const SettingsSheet({super.key, required this.orchestrator});

  final AssistantOrchestrator orchestrator;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  final _keyController = TextEditingController();
  final _storefrontController = TextEditingController();
  final _trustedController = TextEditingController();
  final _pcUrlController = TextEditingController();
  final _pcTokenController = TextEditingController();
  bool _savingKey = false;
  bool _hasPcToken = false;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final url = await widget.orchestrator.bridge.getSetting('business_storefront_url');
    final trusted = await widget.orchestrator.bridge.getSetting('trusted_whatsapp_contacts');
    final pcCfg = await widget.orchestrator.bridge.getPcConfig();
    if (!mounted) return;
    _storefrontController.text = url ?? '';
    _trustedController.text = trusted ?? '';
    _pcUrlController.text = pcCfg['url']?.toString() ?? '';
    setState(() => _hasPcToken = pcCfg['has_token'] == true);
  }

  @override
  void dispose() {
    _keyController.dispose();
    _storefrontController.dispose();
    _trustedController.dispose();
    _pcUrlController.dispose();
    _pcTokenController.dispose();
    super.dispose();
  }

  Future<void> _savePcConfig() async {
    final url = _pcUrlController.text.trim();
    final tokenRaw = _pcTokenController.text.trim();
    final res = await widget.orchestrator.bridge.savePcConfig(
      url: url,
      token: tokenRaw.isNotEmpty ? tokenRaw : null,
    );
    _pcTokenController.clear();
    if (!mounted) return;
    setState(() {
      _hasPcToken = res['has_token'] == true;
      _statusMsg = 'Saved Windows PC Companion settings (token encrypted in Keystore).';
    });
  }

  Future<void> _testPcConnection() async {
    final res = await widget.orchestrator.bridge.pcCommand(
      action: 'system_status',
      urlOverride: _pcUrlController.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _statusMsg = res['ok'] == true
          ? 'PC online: ${res['os']} (${res['disk_free_gb']} GB free)'
          : (res['reason']?.toString() ?? 'Could not reach PC Companion.');
    });
  }

  Future<void> _saveApiKey() async {
    final raw = _keyController.text.trim();
    if (raw.isEmpty) return;
    setState(() {
      _savingKey = true;
      _statusMsg = null;
    });
    try {
      await widget.orchestrator.saveGeminiApiKey(raw);
      _keyController.clear();
      setState(() => _statusMsg = 'Key encrypted & saved locally in Android Keystore.');
    } catch (e) {
      setState(() => _statusMsg = 'Could not save key: $e');
    } finally {
      if (mounted) setState(() => _savingKey = false);
    }
  }

  Future<void> _clearApiKey() async {
    setState(() => _savingKey = true);
    await widget.orchestrator.saveGeminiApiKey('');
    if (mounted) {
      setState(() {
        _savingKey = false;
        _statusMsg = 'API key removed.';
      });
    }
  }

  Future<void> _saveWorkflowPrefs() async {
    await widget.orchestrator.bridge.putSetting(
      'business_storefront_url',
      _storefrontController.text.trim(),
    );
    await widget.orchestrator.setTrustedContacts(_trustedController.text.trim());
    if (mounted) {
      setState(() => _statusMsg = 'Saved workflow & trusted contact preferences.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.orchestrator,
      builder: (context, _) {
        final o = widget.orchestrator;
        final teluguReady = o.voice.ttsTeluguStatus == 'AVAILABLE';
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 12,
              bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.85,
              ),
              child: ListView(
                shrinkWrap: true,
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
                      const Expanded(
                        child: Text(
                          'Settings & Permissions',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            color: JarvisTheme.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => o.refreshStatus(),
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        tooltip: 'Refresh status',
                      ),
                    ],
                  ),
                  if (_statusMsg != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: JarvisTheme.accentSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _statusMsg!,
                        style: const TextStyle(color: JarvisTheme.accent, fontSize: 13),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _sectionLabel('Permissions Overview'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _BucketPill(
                        label: '${o.grantedPermissionCount} Granted',
                        color: JarvisTheme.accent,
                      ),
                      const SizedBox(width: 8),
                      _BucketPill(
                        label: '${o.missingPermissionCount} Missing',
                        color: JarvisTheme.textSecondary,
                      ),
                      const SizedBox(width: 8),
                      _BucketPill(
                        label: '${o.restrictedPermissionCount} Restricted',
                        color: JarvisTheme.warning,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...o.permissions.map((perm) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _PermissionTile(
                          item: perm,
                          onAction: () {
                            if (perm.key == 'screen_vision') {
                              o.toggleScreenVision();
                            } else if (perm.isPermanentlyDenied || perm.isRebindNeeded || perm.state == 'OPTIMIZED') {
                              o.openPermissionSettings(perm.key);
                            } else {
                              o.requestPermission(perm.key);
                            }
                          },
                        ),
                      )),
                  const SizedBox(height: 16),
                  _sectionLabel('Connected AI & Creative Apps'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: o.aiApps.isEmpty
                        ? const Text(
                            'Tap refresh to scan installed AI and creative apps.',
                            style: TextStyle(fontSize: 12, color: JarvisTheme.textSecondary),
                          )
                        : Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final app in o.aiApps)
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(
                                    '${app['display_name']} • ${app['status'] == 'INSTALLED' ? 'Ready' : (app['status'] == 'WEB_VIA_CHROME' ? 'Chrome' : (app['status'] == 'WEB_FALLBACK_ONLY' ? 'Web' : 'Missing'))}',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                            ],
                          ),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('Authorization Policy'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Auto-run routine commands',
                                style: TextStyle(fontSize: 14, color: JarvisTheme.textPrimary),
                              ),
                            ),
                            Switch(
                              value: o.policy.autoExecuteRoutine,
                              onChanged: o.setAutoExecuteRoutine,
                            ),
                          ],
                        ),
                        const Text(
                          'Opens apps, searches, plays media, navigates, and inspects authorized screens without asking twice.',
                          style: TextStyle(fontSize: 12, color: JarvisTheme.textSecondary),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'WhatsApp sending policy',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: JarvisTheme.textPrimary),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final mp in MessagingPolicy.values)
                              ChoiceChip(
                                label: Text(mp.label, style: const TextStyle(fontSize: 11)),
                                selected: o.policy.messagingPolicy == mp,
                                onSelected: (_) => o.setMessagingPolicy(mp),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('Workflows & Trusted Contacts'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _storefrontController,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            hintText: 'https://your-store.example (real product photos)',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _trustedController,
                          decoration: const InputDecoration(
                            hintText: 'Trusted WhatsApp contacts (English or తెలుగు)',
                          ),
                        ),
                        const SizedBox(height: 10),
                        FilledButton.tonal(
                          onPressed: _saveWorkflowPrefs,
                          child: const Text('Save Workflow Settings'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('Voice & Language'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final opt in const [
                              ('en-IN', 'English (IN)'),
                              ('te-IN', 'తెలుగు (te-IN)'),
                              ('hi-IN', 'Hindi (IN)'),
                              ('en-US', 'English (US)'),
                            ])
                              ChoiceChip(
                                label: Text(opt.$2, style: const TextStyle(fontSize: 12)),
                                selected: o.voice.locale == opt.$1,
                                onSelected: (_) => o.setSpeechLocale(opt.$1),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          teluguReady
                              ? 'Telugu voice playback: Ready'
                              : 'Telugu voice playback: ${o.voice.ttsTeluguStatus.replaceAll('_', ' ').toLowerCase()}',
                          style: TextStyle(
                            fontSize: 12,
                            color: teluguReady ? JarvisTheme.accent : JarvisTheme.warning,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Speak replies after voice commands',
                                style: TextStyle(fontSize: 14),
                              ),
                            ),
                            Switch(
                              value: o.speakReplies,
                              onChanged: o.toggleSpeakReplies,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('AI Connection (Gemini — Preserved)'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              o.aiConfig.hasGeminiKey ? Icons.lock_rounded : Icons.lock_open_rounded,
                              size: 16,
                              color: o.aiConfig.hasGeminiKey ? JarvisTheme.accent : JarvisTheme.warning,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                o.aiConfig.hasGeminiKey
                                    ? 'Gemini connected (key hidden in Keystore)'
                                    : 'Not configured — offline direct tools active',
                                style: const TextStyle(fontSize: 13, color: JarvisTheme.textPrimary),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _keyController,
                          obscureText: true,
                          enableSuggestions: false,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            hintText: 'Paste Gemini API key to update',
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            FilledButton(
                              onPressed: _savingKey ? null : _saveApiKey,
                              child: const Text('Save Key'),
                            ),
                            if (o.aiConfig.hasGeminiKey) ...[
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: _savingKey ? null : _clearApiKey,
                                style: TextButton.styleFrom(foregroundColor: JarvisTheme.danger),
                                child: const Text('Remove'),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('Windows PC Companion'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _hasPcToken ? Icons.laptop_windows_rounded : Icons.desktop_access_disabled_rounded,
                              size: 16,
                              color: _hasPcToken ? JarvisTheme.accent : JarvisTheme.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _hasPcToken
                                    ? 'Pairing token saved (hidden in Keystore)'
                                    : 'Optional — run pc_companion/jarvis_pc_agent.py on Windows',
                                style: const TextStyle(fontSize: 12, color: JarvisTheme.textPrimary),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _pcUrlController,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            hintText: 'http://192.168.1.x:8787 or https://...',
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _pcTokenController,
                          obscureText: true,
                          enableSuggestions: false,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            hintText: 'Paste JARVIS_PC_TOKEN',
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            FilledButton.tonal(
                              onPressed: _savePcConfig,
                              child: const Text('Save PC'),
                            ),
                            OutlinedButton(
                              onPressed: _testPcConnection,
                              child: const Text('Test PC'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('Evolution & Self-Diagnosis'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${o.evolution.totalRuns} run(s) • ${(o.evolution.overallSuccessRate * 100).toStringAsFixed(0)}% success • ${o.evolution.checkpoints.length} checkpoint(s)',
                          style: const TextStyle(fontSize: 12, color: JarvisTheme.textPrimary, fontWeight: FontWeight.w500),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          o.evolution.proposals.isEmpty
                              ? 'Safe measurable learning only — never modifies signing keys, credentials, or user data.'
                              : '${o.evolution.proposals.length} proposal(s): ${o.evolution.proposals.first.title}',
                          style: const TextStyle(fontSize: 11, color: JarvisTheme.textSecondary),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            FilledButton.tonal(
                              onPressed: () {
                                final props = o.evolution.diagnose(
                                  tasks: o.scheduler.tasks,
                                  permissions: o.permissions,
                                  aiApps: o.aiApps,
                                );
                                setState(() {
                                  _statusMsg = 'Diagnosis found ${props.length} improvement proposal(s).';
                                });
                              },
                              child: const Text('Diagnose'),
                            ),
                            OutlinedButton(
                              onPressed: () async {
                                final cp = await o.evolution.createCheckpoint('Manual baseline');
                                if (mounted) {
                                  setState(() => _statusMsg = 'Saved evolution checkpoint (${cp.id}).');
                                }
                              },
                              child: const Text('Checkpoint'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sectionLabel(String label) => Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
          color: JarvisTheme.textSecondary,
        ),
      );

  BoxDecoration _cardDecoration() => BoxDecoration(
        color: JarvisTheme.surfaceRaised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: JarvisTheme.border),
      );
}

class _BucketPill extends StatelessWidget {
  const _BucketPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({required this.item, required this.onAction});

  final PermissionItem item;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final bucket = item.effectiveBucket;
    final color = switch (bucket) {
      'granted' => JarvisTheme.accent,
      'restricted' => JarvisTheme.warning,
      _ => JarvisTheme.textSecondary,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: JarvisTheme.surfaceRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: JarvisTheme.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            bucket == 'granted'
                ? Icons.check_circle_rounded
                : (bucket == 'restricted' ? Icons.info_outline_rounded : Icons.radio_button_unchecked_rounded),
            size: 18,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style: const TextStyle(
                    color: JarvisTheme.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.description,
                  style: const TextStyle(color: JarvisTheme.textSecondary, fontSize: 12),
                ),
                if (bucket != 'granted' && item.settingsHint.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    item.settingsHint,
                    style: TextStyle(color: color, fontSize: 11),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: item.isReady && item.key != 'screen_vision' ? null : onAction,
            style: TextButton.styleFrom(
              foregroundColor: color,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              minimumSize: const Size(0, 32),
            ),
            child: Text(
              item.key == 'screen_vision' && item.isReady ? 'Stop' : item.displayStatus,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
