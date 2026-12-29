import 'models.dart';
import 'native_bridge.dart';

/// Central authorization policy persisted in existing SQLite app_settings.
///
/// Eliminates redundant confirmation loops while keeping irreversible or
/// sensitive actions protected according to user configuration and Android rules.
class AuthorizationPolicy {
  AuthorizationPolicy(this._bridge);

  final JarvisBridge _bridge;

  bool autoExecuteRoutine = true;
  MessagingPolicy messagingPolicy = MessagingPolicy.askUntrusted;
  Set<String> trustedContacts = {};

  Future<void> load() async {
    final autoRaw = await _bridge.getSetting(keyAutoRoutine);
    autoExecuteRoutine = autoRaw != '0';

    final msgRaw = await _bridge.getSetting(keyMessagingPolicy);
    messagingPolicy = MessagingPolicyWire.fromWire(msgRaw);

    final trustedRaw = (await _bridge.getSetting(keyTrustedContacts)) ?? '';
    trustedContacts = _parseContacts(trustedRaw);
  }

  Future<void> setAutoExecuteRoutine(bool enabled) async {
    autoExecuteRoutine = enabled;
    await _bridge.putSetting(keyAutoRoutine, enabled ? '1' : '0');
  }

  Future<void> setMessagingPolicy(MessagingPolicy policy) async {
    messagingPolicy = policy;
    await _bridge.putSetting(keyMessagingPolicy, policy.wire);
  }

  Future<void> setTrustedContactsRaw(String raw) async {
    trustedContacts = _parseContacts(raw);
    await _bridge.putSetting(keyTrustedContacts, raw.trim());
  }

  /// Matches exact or unambiguous substring tokens for English and Telugu contact names.
  bool isTrustedContact(String candidateName) {
    final clean = candidateName.trim().toLowerCase();
    if (clean.isEmpty) return false;
    for (final trusted in trustedContacts) {
      if (clean == trusted || clean.contains(trusted) || trusted.contains(clean)) {
        return true;
      }
    }
    return false;
  }

  /// Decides whether a WhatsApp send may proceed automatically (still verified
  /// against the actual WhatsApp conversation header before tapping Send).
  bool shouldAutoSendWhatsApp(String contactName) {
    return switch (messagingPolicy) {
      MessagingPolicy.alwaysAsk => false,
      MessagingPolicy.autoSendAuthorized => true,
      MessagingPolicy.askUntrusted => isTrustedContact(contactName),
    };
  }

  Set<String> _parseContacts(String raw) => raw
      .split(',')
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty)
      .toSet();

  static const String keyAutoRoutine = 'auth_auto_execute_routine';
  static const String keyMessagingPolicy = 'auth_messaging_policy';
  static const String keyTrustedContacts = 'trusted_whatsapp_contacts';
}
