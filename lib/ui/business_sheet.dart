import 'package:material_ui/material_ui.dart';

import '../core/orchestrator.dart';
import 'jarvis_theme.dart';

/// Compact GRACE OF LORD Fourthwall Business Workspace sheet.
///
/// Strictly factual: displays real storefront audits, sampled products,
/// monitors, and organic workflow triggers without inventing sales or orders.
class BusinessSheet extends StatefulWidget {
  const BusinessSheet({super.key, required this.orchestrator});

  final AssistantOrchestrator orchestrator;

  @override
  State<BusinessSheet> createState() => _BusinessSheetState();
}

class _BusinessSheetState extends State<BusinessSheet> {
  final _urlController = TextEditingController();
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _urlController.text = widget.orchestrator.business.storefrontUrl;
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _saveAndAudit() async {
    final url = _urlController.text.trim();
    if (!url.startsWith('https://')) {
      setState(() => _statusMsg = 'Enter an HTTPS URL (e.g. https://grace-of-lord-shop.fourthwall.com).');
      return;
    }
    await widget.orchestrator.business.saveStorefrontUrl(url);
    final res = await widget.orchestrator.business.runAudit();
    if (mounted) {
      setState(() => _statusMsg = res['reason']?.toString() ?? 'Audit finished.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.orchestrator,
      builder: (context, _) {
        final bw = widget.orchestrator.business;
        final audit = bw.lastAudit;
        final products = (audit?['sampled_products'] as List?)?.whereType<Map>().toList() ?? [];
        final issues = (audit?['issues'] as List?)?.map((e) => e.toString()).toList() ?? [];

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
                maxHeight: MediaQuery.sizeOf(context).height * 0.8,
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
                  const Text(
                    'GRACE OF LORD',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                      color: JarvisTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'GRACE OF LORD — USA & UK (Zero Budget) • Public audit, AI campaigns & order checks',
                    style: TextStyle(fontSize: 12, color: JarvisTheme.textSecondary),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _urlController,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      hintText: 'https://grace-of-lord-shop.fourthwall.com',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonal(
                        onPressed: bw.auditing ? null : _saveAndAudit,
                        child: Text(bw.auditing ? 'Auditing...' : 'Save & Audit'),
                      ),
                      FilledButton(
                        onPressed: () {
                          Navigator.pop(context);
                          widget.orchestrator.runGraceOfLordWorkflow(includeVideo: true);
                        },
                        child: const Text('Start Campaign'),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          Navigator.pop(context);
                          widget.orchestrator.checkOrdersNow();
                        },
                        child: const Text('Check Orders'),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          Navigator.pop(context);
                          widget.orchestrator.findCustomersNow();
                        },
                        child: const Text('Find Customers'),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          Navigator.pop(context);
                          widget.orchestrator.improveLatestCampaign();
                        },
                        child: const Text('Make Better'),
                      ),
                    ],
                  ),
                  if (_statusMsg != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: JarvisTheme.surfaceRaised,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: JarvisTheme.border),
                      ),
                      child: Text(
                        _statusMsg!,
                        style: const TextStyle(fontSize: 12, color: JarvisTheme.textPrimary),
                      ),
                    ),
                  ],
                  if (audit != null) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'Zero-Order / Conversion Diagnosis',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: JarvisTheme.accent),
                    ),
                    const SizedBox(height: 6),
                    for (final finding in bw.diagnoseZeroOrders(audit))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('• $finding', style: const TextStyle(fontSize: 12, color: JarvisTheme.textSecondary)),
                      ),
                  ],
                  if (issues.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'Presentation Issues',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: JarvisTheme.warning),
                    ),
                    const SizedBox(height: 6),
                    for (final issue in issues)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('• $issue', style: const TextStyle(fontSize: 12, color: JarvisTheme.textSecondary)),
                      ),
                  ],
                  if (products.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'Sampled Real Products',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: JarvisTheme.textSecondary),
                    ),
                    const SizedBox(height: 6),
                    for (final p in products)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: JarvisTheme.surfaceRaised,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: JarvisTheme.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p['title']?.toString() ?? 'Product',
                              style: const TextStyle(color: JarvisTheme.textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${p['price'] ?? 'no price'} ${p['currency'] ?? ''}'.trim(),
                              style: const TextStyle(color: JarvisTheme.accent, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                  ],
                  if (widget.orchestrator.delegation.workflows.any((w) => w.contentPack.isNotEmpty)) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'Latest Social Content Pack (Draft)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: JarvisTheme.accent),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: JarvisTheme.surfaceRaised,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: JarvisTheme.border),
                      ),
                      child: SelectableText(
                        widget.orchestrator.delegation.workflows
                            .firstWhere((w) => w.contentPack.isNotEmpty)
                            .contentPack,
                        style: const TextStyle(fontSize: 11, color: JarvisTheme.textPrimary, height: 1.4),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Text(
                    'Analytics note: public storefront inspection only. Live orders, traffic, and revenue require authenticated Fourthwall access.',
                    style: TextStyle(fontSize: 11, color: JarvisTheme.textSecondary),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
