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

  /// Classifies an in-app approval dialog honestly so routine authorized
  /// prompts can be handled smoothly while protected OS permissions, sign-in,
  /// financial/paid actions, security changes, public posting, and unknown
  /// dialogs always stay with the user.
  AppApprovalClassification classifyAppApprovalPrompt({
    required String appPackage,
    required String dialogText,
  }) {
    final text = dialogText.trim().toLowerCase();
    final pkg = appPackage.trim();
    if (text.isEmpty) {
      return AppApprovalClassification(
        appPackage: pkg,
        requestedAction: 'Unknown empty dialog',
        bucket: 'USER_APPROVAL_REQUIRED',
        reason: 'Dialog content could not be read clearly — requiring manual user review.',
      );
    }

    final protectedPatterns = <String, String>{
      'permission|allow .* to access|while using the app|only this time':
          'Protected Android OS permission request',
      'sign in|log in|password|passkey|2fa|verification code|otp|captcha|verify you are human':
          'Account authentication / verification request',
      'pay |payment|purchase|buy |subscribe|subscription|checkout|billing|bank|credit|upi|razorpay|stripe':
          'Financial or paid action (blocked by zero-spending policy)',
      'security|uninstall|delete account|reset|admin|device owner|restricted settings':
          'Security or destructive account action',
      'publish|post publicly|go live|share publicly':
          'Public publishing action requiring explicit user authorization',
    };
    for (final entry in protectedPatterns.entries) {
      if (RegExp(entry.key, caseSensitive: false).hasMatch(text)) {
        return AppApprovalClassification(
          appPackage: pkg,
          requestedAction: dialogText.trim().length > 140
              ? dialogText.trim().substring(0, 140)
              : dialogText.trim(),
          bucket: 'USER_APPROVAL_REQUIRED',
          reason: entry.value,
        );
      }
    }

    final routineAllowed = autoExecuteRoutine &&
        RegExp(
          r'^(got it|ok|okay|save draft|not now|maybe later|skip|dismiss|close|continue editing|accept cookies)$',
          caseSensitive: false,
        ).hasMatch(text);
    if (routineAllowed) {
      return AppApprovalClassification(
        appPackage: pkg,
        requestedAction: dialogText.trim(),
        bucket: 'ROUTINE_SAFE',
        reason: 'Non-sensitive routine UI prompt inside user authorization.',
      );
    }

    return AppApprovalClassification(
      appPackage: pkg,
      requestedAction: dialogText.trim().length > 140
          ? dialogText.trim().substring(0, 140)
          : dialogText.trim(),
      bucket: 'USER_APPROVAL_REQUIRED',
      reason: 'Unrecognized approval prompt — keeping user in control.',
    );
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

class AppApprovalClassification {
  const AppApprovalClassification({
    required this.appPackage,
    required this.requestedAction,
    required this.bucket, // ROUTINE_SAFE | USER_APPROVAL_REQUIRED
    required this.reason,
  });

  final String appPackage;
  final String requestedAction;
  final String bucket;
  final String reason;

  Map<String, dynamic> toJson() => {
        'app_package': appPackage,
        'requested_action': requestedAction,
        'bucket': bucket,
        'reason': reason,
      };
}
