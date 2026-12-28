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

  Future<void> load() async {
    storefrontUrl = (await _bridge.getSetting('business_storefront_url')) ?? '';
    projects = await _bridge.listProjectContexts();
    monitors = await _bridge.listWebsiteMonitors();
    if (projects.every((p) => p['id'] != graceContextId)) {
      await _bridge.upsertProjectContext(
        id: graceContextId,
        title: 'GRACE OF LORD',
        summary: 'Fourthwall storefront workspace — public audit, real product staging, and US/UK organic marketing drafts.',
        designNotes: 'Use real product photographs only. No fake reviews, spam, or invented sales metrics.',
        lastDecision: 'Workspace initialized.',
      );
      projects = await _bridge.listProjectContexts();
    }
    notifyListeners();
  }

  Future<void> saveStorefrontUrl(String url) async {
    final cleaned = url.trim();
    storefrontUrl = cleaned;
    await _bridge.putSetting('business_storefront_url', cleaned);
    if (cleaned.startsWith('https://')) {
      await _bridge.upsertWebsiteMonitor(
        id: 'mon_grace_storefront',
        label: 'GRACE OF LORD Storefront',
        url: cleaned,
      );
      monitors = await _bridge.listWebsiteMonitors();
    }
    notifyListeners();
  }

  Future<Map<String, dynamic>> runAudit() async {
    if (!storefrontUrl.startsWith('https://')) {
      return {
        'ok': false,
        'reason': 'Save an HTTPS Fourthwall URL first (e.g. https://graceoflord.fourthwall.com).',
      };
    }
    auditing = true;
    notifyListeners();
    try {
      final result = await _bridge.auditFourthwallStorefront(storefrontUrl);
      lastAudit = result;
      await _bridge.upsertProjectContext(
        id: graceContextId,
        title: 'GRACE OF LORD',
        summary: result['reason']?.toString() ?? 'Audit completed.',
        designNotes: 'Public storefront inspection only — live orders/analytics require authenticated Fourthwall dashboard access.',
        lastDecision: 'Audited $storefrontUrl',
        status: result['ok'] == true ? 'ACTIVE' : 'NEEDS_ATTENTION',
      );
      projects = await _bridge.listProjectContexts();
      return result;
    } finally {
      auditing = false;
      notifyListeners();
    }
  }
}
