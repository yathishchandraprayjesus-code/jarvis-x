import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/orchestrator.dart';
import 'jarvis_theme.dart';

/// Compact single-sheet Settings & Permissions dashboard.
///
/// Never displays raw stored API keys — only Connected / Not configured status.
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
  bool _savingKey = false;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final url = await widget.orchestrator.bridge.getSetting('business_storefront_url');
    final trusted = await widget.orchestrator.bridge.getSetting('trusted_whatsapp_contacts');
    if (!mounted) return;
    _storefrontController.text = url ?? '';
    _trustedController.text = trusted ?? '';
  }

  @override
  void dispose() {
    _keyController.dispose();
    _storefrontController.dispose();
    _trustedController.dispose();
    super.dispose();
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
    await widget.orchestrator.bridge.putSetting(
      'trusted_whatsapp_contacts',
      _trustedController.text.trim(),
    );
    if (mounted) {
      setState(() => _statusMsg = 'Saved workflow preferences.');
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
                maxHeight: MediaQuery.sizeOf(context).height * 0.84,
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
                      const Text(
                        'Settings & Permissions',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: JarvisTheme.textPrimary,
                        ),
                      ),
                      const Spacer(),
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
                  const SizedBox(height: 18),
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
                              : 'Telugu voice playback: ${o.voice.ttsTeluguStatus.replaceAll('_', ' ').toLowerCase()} (install Telugu voice in Google Speech Services if needed).',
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
                  const SizedBox(height: 18),
                  _sectionLabel('AI Connection (Optional BYO Key)'),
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
                                    : 'Not configured — offline direct tools only',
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
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final model in const [
                              'gemini-3.5-flash-lite',
                              'gemini-3.1-flash-lite',
                              'gemini-3-flash-preview',
                            ])
                              ChoiceChip(
                                label: Text(model, style: const TextStyle(fontSize: 11)),
                                selected: o.aiConfig.model == model,
                                onSelected: (_) => o.setGeminiModel(model),
                              ),
                          ],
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
                  const SizedBox(height: 18),
                  _sectionLabel('Permissions (Live Android 14 Status)'),
                  const SizedBox(height: 8),
                  ...o.permissions.map((perm) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _PermissionTile(
                          item: perm,
                          onAction: () {
                            if (perm.key == 'screen_vision') {
                              o.toggleScreenVision();
                            } else if (perm.isPermanentlyDenied || perm.isRebindNeeded) {
                              o.openPermissionSettings(perm.key);
                            } else {
                              o.requestPermission(perm.key);
                            }
                          },
                        ),
                      )),
                  const SizedBox(height: 14),
                  _sectionLabel('Workflows'),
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
                            hintText: 'https://your-store.example (for real product photos)',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _trustedController,
                          decoration: const InputDecoration(
                            hintText: 'Trusted WhatsApp contacts (comma-separated)',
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

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({required this.item, required this.onAction});

  final PermissionItem item;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final color = item.isReady
        ? JarvisTheme.accent
        : (item.isPartial || item.isRebindNeeded || item.state == 'OPTIMIZED'
            ? JarvisTheme.warning
            : JarvisTheme.textSecondary);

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
            item.isReady ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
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
