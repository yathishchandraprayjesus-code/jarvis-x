import 'package:flutter/foundation.dart';

import 'native_bridge.dart';

/// Manages the GRACE OF LORD Fourthwall business workspace using existing
/// project_contexts and website_monitors SQLite tables.
///
/// Strictly factual: never fabricates orders, customers, revenue, or traffic.
class BusinessWorkspace extends ChangeNotifier {
  BusinessWorkspace(this._bridge);

  final JarvisBridge _bridge;

  String storefrontUrl = '';
  Map<String, dynamic>? lastAudit;
  List<Map<String, dynamic>> monitors = [];
  List<Map<String, dynamic>> projects = [];
  bool auditing = false;

  static const String graceContextId = 'proj_grace_of_lord';
  static const String defaultStorefrontUrl =
      'https://grace-of-lord-shop.fourthwall.com';
  static const String dashboardUrl = 'https://fourthwall.com/dashboard';

  Future<void> load() async {
    final saved = (await _bridge.getSetting('business_storefront_url'))?.trim() ?? '';
    storefrontUrl = saved.isNotEmpty ? saved : defaultStorefrontUrl;
    projects = await _bridge.listProjectContexts();
    monitors = await _bridge.listWebsiteMonitors();
    if (projects.every((p) => p['id'] != graceContextId)) {
      await _bridge.upsertProjectContext(
        id: graceContextId,
        title: 'GRACE OF LORD',
        summary: 'Fourthwall storefront workspace ($storefrontUrl) — USA/UK organic zero-budget operations.',
        designNotes: 'Use real product photographs only. Strict zero budget. No fake reviews, spam, or invented sales metrics.',
        lastDecision: 'Workspace initialized with default storefront URL.',
      );
      projects = await _bridge.listProjectContexts();
    }
    notifyListeners();
  }

  Future<void> saveStorefrontUrl(String url) async {
    final cleaned = url.trim();
    storefrontUrl = cleaned.isNotEmpty ? cleaned : defaultStorefrontUrl;
    await _bridge.putSetting('business_storefront_url', storefrontUrl);
    if (storefrontUrl.startsWith('https://')) {
      await _bridge.upsertWebsiteMonitor(
        id: 'mon_grace_storefront',
        label: 'GRACE OF LORD Storefront',
        url: storefrontUrl,
      );
      monitors = await _bridge.listWebsiteMonitors();
    }
    notifyListeners();
  }

  Future<Map<String, dynamic>> runAudit() async {
    final target = storefrontUrl.trim().isNotEmpty ? storefrontUrl.trim() : defaultStorefrontUrl;
    if (!target.startsWith('https://')) {
      return {
        'ok': false,
        'reason': 'Save an HTTPS Fourthwall URL first (e.g. $defaultStorefrontUrl).',
      };
    }
    auditing = true;
    notifyListeners();
    try {
      final result = await _bridge.auditFourthwallStorefront(target);
      lastAudit = result;
      await _bridge.upsertProjectContext(
        id: graceContextId,
        title: 'GRACE OF LORD',
        summary: result['reason']?.toString() ?? 'Audit completed.',
        designNotes: 'Public storefront inspection only — live orders/visitors require authenticated Fourthwall dashboard access.',
        lastDecision: 'Audited $target',
        status: result['ok'] == true ? 'ACTIVE' : 'NEEDS_ATTENTION',
      );
      projects = await _bridge.listProjectContexts();
      return result;
    } finally {
      auditing = false;
      notifyListeners();
    }
  }

  /// Derives concrete conversion/presentation blockers strictly from real audit data.
  List<String> diagnoseZeroOrders(Map<String, dynamic>? audit) {
    if (audit == null || audit['ok'] != true) {
      return const [
        'Public storefront could not be verified yet — check uptime/HTTPS URL before driving traffic.',
      ];
    }
    final findings = <String>[];
    final issues = (audit['issues'] as List?)?.map((e) => e.toString()).toList() ?? [];
    findings.addAll(issues);

    final sampled = (audit['sampled_products'] as List?)?.whereType<Map>().toList() ?? [];
    if (sampled.isEmpty) {
      findings.add('No readable product pages sampled from HTML — verify products are published and public.');
    }
    for (final p in sampled) {
      final pTitle = p['title']?.toString() ?? 'Product';
      final pIssues = (p['issues'] as List?)?.map((e) => e.toString()).toList() ?? [];
      if (pIssues.isNotEmpty) {
        findings.add('$pTitle: ${pIssues.join(', ')}.');
      }
    }
    if (findings.isEmpty) {
      findings.add('No missing basic metadata detected on sampled pages; focus next on US/UK organic reach hooks and clearer product storytelling (live visitor funnel requires authenticated Fourthwall Analytics).');
    }
    return findings;
  }
}
