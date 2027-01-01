import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/orchestrator.dart';
import 'jarvis_theme.dart';

/// Compact single-sheet Settings, Authorization Policy & Permissions dashboard.
///
/// Shows Granted / Missing / Restricted counts clearly and never displays or
/// asks the user to enter a Gemini API key.
class SettingsSheet extends StatefulWidget {
  const SettingsSheet({super.key, required this.orchestrator});

  final AssistantOrchestrator orchestrator;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  final _storefrontController = TextEditingController();
  final _trustedController = TextEditingController();
  final _pcUrlController = TextEditingController();
  final _pcTokenController = TextEditingController();
  final _reportPhoneController = TextEditingController();
  final _styleController = TextEditingController();
  final _memKeyController = TextEditingController();
  final _memValController = TextEditingController();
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
    _storefrontController.text = url ?? widget.orchestrator.business.storefrontUrl;
    _trustedController.text = trusted ?? '';
    _pcUrlController.text = pcCfg['url']?.toString() ?? '';
    _reportPhoneController.text = widget.orchestrator.promptEngine.reportPhoneNumber;
    _styleController.text = widget.orchestrator.promptEngine.preferredStyle;
    setState(() => _hasPcToken = pcCfg['has_token'] == true);
  }

  @override
  void dispose() {
    _storefrontController.dispose();
    _trustedController.dispose();
    _pcUrlController.dispose();
    _pcTokenController.dispose();
    _reportPhoneController.dispose();
    _styleController.dispose();
    _memKeyController.dispose();
    _memValController.dispose();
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

  Future<void> _saveWorkflowPrefs() async {
    await widget.orchestrator.business.saveStorefrontUrl(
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
                          o.voice.recognizerAvailable
                              ? 'Speech recognition: Ready${o.voice.recognizerPackage.isNotEmpty ? ' (${o.voice.recognizerPackage})' : ''}'
                              : 'Speech recognition: Unavailable — check Google Speech Services / default voice input',
                          style: TextStyle(
                            fontSize: 12,
                            color: o.voice.recognizerAvailable ? JarvisTheme.accent : JarvisTheme.danger,
                          ),
                        ),
                        const SizedBox(height: 4),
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
                  _sectionLabel('AI Service'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Row(
                      children: [
                        Icon(
                          o.aiConfig.configured ? Icons.verified_user_outlined : Icons.bolt_outlined,
                          size: 16,
                          color: o.aiConfig.configured ? JarvisTheme.accent : JarvisTheme.textSecondary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                o.aiConfig.configured
                                    ? 'Connected automatically (${o.aiConfig.model})'
                                    : 'Direct device mode (${o.aiConfig.model})',
                                style: const TextStyle(fontSize: 13, color: JarvisTheme.textPrimary),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                o.aiConfig.mode == 'backend'
                                    ? 'Authenticated via protected backend proxy.'
                                    : (o.aiConfig.mode == 'device_keystore'
                                        ? 'Using protected device configuration.'
                                        : 'Runs local & external app workflows directly.'),
                                style: const TextStyle(fontSize: 11, color: JarvisTheme.textSecondary),
                              ),
                            ],
                          ),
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
                            hintText: 'https://... or http://127.0.0.1:8787 (adb reverse)',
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
                  const SizedBox(height: 16),
                  _sectionLabel('Operator & Learned Preferences'),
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
                                'Proactive voice reports',
                                style: TextStyle(fontSize: 13, color: JarvisTheme.textPrimary),
                              ),
                            ),
                            Switch(
                              value: o.promptEngine.proactiveVoiceReports,
                              onChanged: (v) => o.promptEngine.updatePreference('proactive_voice_reports', v ? 'true' : 'false'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _reportPhoneController,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            hintText: 'Report phone number (for "Call me")',
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _styleController,
                          decoration: const InputDecoration(
                            hintText: 'Preferred creative style (e.g. minimal, clean)',
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Preferred design tool',
                          style: TextStyle(fontSize: 12, color: JarvisTheme.textSecondary),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final opt in const [('canva', 'Canva'), ('adobe_express', 'Adobe Express')])
                              ChoiceChip(
                                label: Text(opt.$2, style: const TextStyle(fontSize: 11)),
                                selected: o.promptEngine.preferredDesignTool == opt.$1,
                                onSelected: (_) => o.promptEngine.updatePreference('preferred_design_tool', opt.$1),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Prompt refiner chain',
                          style: TextStyle(fontSize: 12, color: JarvisTheme.textSecondary),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final opt in const [('chatgpt', 'ChatGPT'), ('gemini_app', 'Gemini'), ('local', 'Local')])
                              ChoiceChip(
                                label: Text(opt.$2, style: const TextStyle(fontSize: 11)),
                                selected: o.promptEngine.preferredPromptRefiner == opt.$1,
                                onSelected: (_) => o.promptEngine.updatePreference('preferred_prompt_refiner', opt.$1),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            FilledButton.tonal(
                              onPressed: () async {
                                await o.promptEngine.updatePreference('report_phone_number', _reportPhoneController.text);
                                await o.promptEngine.updatePreference('preferred_style', _styleController.text);
                                if (mounted) {
                                  setState(() => _statusMsg = 'Saved operator & creative preferences.');
                                }
                              },
                              child: const Text('Save Preferences'),
                            ),
                            if (o.promptEngine.observations.isNotEmpty)
                              OutlinedButton(
                                onPressed: () async {
                                  await o.promptEngine.clearAllObservations();
                                  _styleController.clear();
                                  if (mounted) {
                                    setState(() => _statusMsg = 'Cleared learned preferences.');
                                  }
                                },
                                child: const Text('Clear Learned'),
                              ),
                          ],
                        ),
                        if (o.promptEngine.observations.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          for (final obs in o.promptEngine.observations.take(5))
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${obs.positive ? '+' : '−'} ${obs.value}',
                                    style: const TextStyle(fontSize: 11, color: JarvisTheme.textSecondary),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(Icons.close_rounded, size: 14, color: JarvisTheme.textSecondary),
                                  onPressed: () => o.promptEngine.deleteObservation(obs.id),
                                  tooltip: 'Delete preference',
                                ),
                              ],
                            ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('Appearance & Theme'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final preset in JarvisThemePreset.values)
                          ChoiceChip(
                            label: Text(preset.label, style: const TextStyle(fontSize: 12)),
                            selected: o.themePreset == preset,
                            onSelected: (_) async {
                              await o.setThemePreset(preset);
                              if (mounted) {
                                setState(() => _statusMsg = 'Theme switched to ${preset.label}.');
                              }
                            },
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('Media Library'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${o.mediaAssets.length} asset(s) ready in workspace',
                                style: const TextStyle(fontSize: 12, color: JarvisTheme.textPrimary),
                              ),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: () async {
                                final res = await o.pickAndAddMedia();
                                if (mounted) {
                                  setState(() => _statusMsg = res['reason']?.toString() ?? 'Updated media library.');
                                }
                              },
                              icon: const Icon(Icons.add_photo_alternate_outlined, size: 16),
                              label: const Text('Add Photo / Video', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (o.mediaAssets.isEmpty)
                          const Text(
                            'Upload real product photos or video clips via Android Storage Access Framework (zero extra permissions).',
                            style: TextStyle(fontSize: 11, color: JarvisTheme.textSecondary),
                          )
                        else
                          for (final asset in o.mediaAssets.take(10))
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      color: JarvisTheme.surface,
                                      child: asset['kind'] != 'video' &&
                                              (asset['path']?.toString().isNotEmpty == true)
                                          ? Image.file(
                                              File(asset['path'].toString()),
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, _, _) => const Icon(
                                                Icons.image_outlined,
                                                size: 16,
                                                color: JarvisTheme.accent,
                                              ),
                                            )
                                          : Icon(
                                              asset['kind'] == 'video'
                                                  ? Icons.videocam_outlined
                                                  : Icons.image_outlined,
                                              size: 16,
                                              color: JarvisTheme.accent,
                                            ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      '${asset['name']} • ${(((asset['size_bytes'] as num?)?.toInt() ?? 0) / 1024).round()} KB • ${asset['source'] == 'user_upload' ? 'upload' : 'store'}',
                                      style: const TextStyle(fontSize: 11, color: JarvisTheme.textPrimary),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.delete_outline_rounded, size: 16, color: JarvisTheme.textSecondary),
                                    tooltip: 'Delete media asset',
                                    onPressed: () async {
                                      final name = asset['name']?.toString() ?? '';
                                      final ok = await o.deleteMediaAsset(name);
                                      if (mounted) {
                                        setState(() => _statusMsg = ok ? 'Removed $name.' : 'Could not remove $name.');
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('Tool Status & Error Diagnostics'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _BucketPill(
                              label: o.voice.recognizerAvailable ? 'STT Ready' : 'STT Unavailable',
                              color: o.voice.recognizerAvailable ? JarvisTheme.accent : JarvisTheme.danger,
                            ),
                            _BucketPill(
                              label: o.vision.active ? 'Vision On' : 'Vision Off',
                              color: o.vision.active ? JarvisTheme.accent : JarvisTheme.textSecondary,
                            ),
                            _BucketPill(
                              label: o.aiConfig.configured ? 'AI Connected' : 'Local Intent Mode',
                              color: o.aiConfig.configured ? JarvisTheme.accent : JarvisTheme.warning,
                            ),
                            _BucketPill(
                              label: '${o.scheduler.tasks.where((t) => t.status == TaskStatus.failed).length} Failed',
                              color: o.scheduler.tasks.any((t) => t.status == TaskStatus.failed)
                                  ? JarvisTheme.danger
                                  : JarvisTheme.accent,
                            ),
                          ],
                        ),
                        if (o.lastErrorMessage.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Last error: ${o.lastErrorMessage}',
                            style: const TextStyle(fontSize: 11, color: JarvisTheme.danger),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () async {
                                final diagText = 'JARVIS X Diagnostics\n'
                                    'Project: ${o.activeProject.name}\n'
                                    'Permissions: ${o.grantedPermissionCount} granted, ${o.missingPermissionCount} missing, ${o.restrictedPermissionCount} restricted\n'
                                    'STT: ${o.voice.recognizerAvailable} (${o.voice.recognizerPackage})\n'
                                    'Vision: ${o.vision.active}\n'
                                    'AI mode: ${o.aiConfig.mode} (${o.aiConfig.model})\n'
                                    'Active tasks: ${o.scheduler.activeTasks.length}\n'
                                    'Last error: ${o.lastErrorMessage.isEmpty ? "none" : o.lastErrorMessage}';
                                await Clipboard.setData(ClipboardData(text: diagText));
                                if (mounted) {
                                  setState(() => _statusMsg = 'Copied live diagnostics to clipboard.');
                                }
                              },
                              icon: const Icon(Icons.copy_rounded, size: 15),
                              label: const Text('Copy Diagnostics', style: TextStyle(fontSize: 12)),
                            ),
                            if (o.lastErrorMessage.isNotEmpty)
                              TextButton(
                                onPressed: () {
                                  o.clearLastError();
                                  setState(() => _statusMsg = 'Cleared last error banner.');
                                },
                                child: const Text('Clear Error', style: TextStyle(fontSize: 12)),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('Memory Controls'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: _cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _memKeyController,
                          decoration: const InputDecoration(hintText: 'Memory label (e.g. brand_voice)'),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _memValController,
                          decoration: const InputDecoration(hintText: 'Value to remember across sessions'),
                        ),
                        const SizedBox(height: 8),
                        FilledButton.tonal(
                          onPressed: () async {
                            final k = _memKeyController.text.trim();
                            final v = _memValController.text.trim();
                            if (k.isEmpty || v.isEmpty) {
                              setState(() => _statusMsg = 'Enter both a memory label and value.');
                              return;
                            }
                            await o.saveUserMemory(k, v);
                            _memKeyController.clear();
                            _memValController.clear();
                            if (mounted) {
                              setState(() => _statusMsg = 'Saved memory "$k".');
                            }
                          },
                          child: const Text('Save Memory'),
                        ),
                        const SizedBox(height: 10),
                        Builder(
                          builder: (_) {
                            final userMems = o.memories.where((m) => !_isInternalMemoryKey(m['key_name']?.toString() ?? '')).toList();
                            final internalCount = o.memories.length - userMems.length;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (userMems.isEmpty)
                                  const Text(
                                    'No custom memories saved yet.',
                                    style: TextStyle(fontSize: 11, color: JarvisTheme.textSecondary),
                                  )
                                else
                                  for (final m in userMems.take(12))
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${m['key_name']}: ${m['content']}',
                                            style: const TextStyle(fontSize: 11, color: JarvisTheme.textPrimary),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          icon: const Icon(Icons.close_rounded, size: 15, color: JarvisTheme.textSecondary),
                                          tooltip: 'Delete memory',
                                          onPressed: () async {
                                            final id = m['id']?.toString() ?? '';
                                            await o.deleteUserMemory(id);
                                            if (mounted) {
                                              setState(() => _statusMsg = 'Deleted memory "${m['key_name']}".');
                                            }
                                          },
                                        ),
                                      ],
                                    ),
                                if (internalCount > 0) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    '$internalCount internal state record(s) (reminders, evolution, collaboration) preserved automatically.',
                                    style: const TextStyle(fontSize: 10, color: JarvisTheme.textSecondary),
                                  ),
                                ],
                              ],
                            );
                          },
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

  static bool _isInternalMemoryKey(String key) {
    final k = key.toLowerCase();
    return k.endsWith('_v1') ||
        k.startsWith('evolution_') ||
        k.startsWith('prompt_profile') ||
        k.startsWith('delegation_') ||
        k.startsWith('task_checkpoint') ||
        k.startsWith('business_') ||
        k.startsWith('jarvis_policy');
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
