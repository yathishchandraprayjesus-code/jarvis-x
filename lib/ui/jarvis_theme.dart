import 'package:material_ui/material_ui.dart';

enum JarvisThemePreset {
  midnightTeal('Midnight Teal'),
  deepViolet('Deep Violet'),
  graphiteGold('Graphite Gold'),
  cleanLight('Clean Light');

  const JarvisThemePreset(this.label);
  final String label;

  static JarvisThemePreset fromWire(String? raw) {
    for (final p in JarvisThemePreset.values) {
      if (p.name == raw) return p;
    }
    return JarvisThemePreset.midnightTeal;
  }
}

/// Calm, minimal, Muse-inspired design tokens — zero heavy glass blur stacks
/// so animations stay crisp and responsive on Samsung One UI 6 devices.
class JarvisTheme {
  JarvisTheme._();

  static const Color bg = Color(0xFF0C0F14);
  static const Color surface = Color(0xFF151A22);
  static const Color surfaceRaised = Color(0xFF1C222D);
  static const Color border = Color(0xFF242C38);
  static const Color textPrimary = Color(0xFFF2F5F9);
  static const Color textSecondary = Color(0xFF8E98A8);
  static const Color accent = Color(0xFF6EE7D8);
  static const Color accentSoft = Color(0xFF163332);
  static const Color thinking = Color(0xFF8B9CFF);
  static const Color warning = Color(0xFFF5B971);
  static const Color danger = Color(0xFFF27D72);
  static const Color userBubble = Color(0xFF202938);

  static ThemeData dark() => forPreset(JarvisThemePreset.midnightTeal);

  static ThemeData forPreset(JarvisThemePreset preset) {
    final (scaffold, surf, raised, bdr, primary, sec, onSurf, onPrim, bright) = switch (preset) {
      JarvisThemePreset.midnightTeal => (
          bg,
          surface,
          surfaceRaised,
          border,
          accent,
          thinking,
          textPrimary,
          const Color(0xFF08201E),
          Brightness.dark,
        ),
      JarvisThemePreset.deepViolet => (
          const Color(0xFF0D0A14),
          const Color(0xFF171324),
          const Color(0xFF211B33),
          const Color(0xFF2E2646),
          const Color(0xFFB794F6),
          const Color(0xFF63D2FF),
          const Color(0xFFF4F1FA),
          const Color(0xFF1D0D36),
          Brightness.dark,
        ),
      JarvisThemePreset.graphiteGold => (
          const Color(0xFF111214),
          const Color(0xFF1A1C20),
          const Color(0xFF24272D),
          const Color(0xFF32363E),
          const Color(0xFFE7C16D),
          const Color(0xFF8FB8DE),
          const Color(0xFFF5F3EE),
          const Color(0xFF251B04),
          Brightness.dark,
        ),
      JarvisThemePreset.cleanLight => (
          const Color(0xFFF4F6F9),
          const Color(0xFFFFFFFF),
          const Color(0xFFECEFF4),
          const Color(0xFFD5DCE6),
          const Color(0xFF0D7C72),
          const Color(0xFF4F5BD5),
          const Color(0xFF141820),
          const Color(0xFFFFFFFF),
          Brightness.light,
        ),
    };
    final scheme = ColorScheme(
      brightness: bright,
      primary: primary,
      onPrimary: onPrim,
      secondary: sec,
      onSecondary: bright == Brightness.dark ? onSurf : Colors.white,
      error: danger,
      onError: Colors.white,
      surface: surf,
      onSurface: onSurf,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: bright,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffold,
      dividerColor: bdr,
      fontFamily: 'sans-serif',
      appBarTheme: AppBarTheme(
        backgroundColor: scaffold,
        foregroundColor: onSurf,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surf,
        modalBackgroundColor: surf,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: raised,
        hintStyle: TextStyle(color: bright == Brightness.dark ? textSecondary : const Color(0xFF5D6776), fontSize: 15),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: bdr),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: bdr),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: primary, width: 1.2),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
    );
  }
}
