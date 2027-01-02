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

class JarvisPalette extends ThemeExtension<JarvisPalette> {
  const JarvisPalette({
    required this.bg,
    required this.surface,
    required this.surfaceRaised,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.accentSoft,
    required this.thinking,
    required this.warning,
    required this.danger,
    required this.userBubble,
    required this.onAccent,
  });

  final Color bg;
  final Color surface;
  final Color surfaceRaised;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;
  final Color accentSoft;
  final Color thinking;
  final Color warning;
  final Color danger;
  final Color userBubble;
  final Color onAccent;

  @override
  JarvisPalette copyWith({
    Color? bg,
    Color? surface,
    Color? surfaceRaised,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? accent,
    Color? accentSoft,
    Color? thinking,
    Color? warning,
    Color? danger,
    Color? userBubble,
    Color? onAccent,
  }) =>
      JarvisPalette(
        bg: bg ?? this.bg,
        surface: surface ?? this.surface,
        surfaceRaised: surfaceRaised ?? this.surfaceRaised,
        border: border ?? this.border,
        textPrimary: textPrimary ?? this.textPrimary,
        textSecondary: textSecondary ?? this.textSecondary,
        accent: accent ?? this.accent,
        accentSoft: accentSoft ?? this.accentSoft,
        thinking: thinking ?? this.thinking,
        warning: warning ?? this.warning,
        danger: danger ?? this.danger,
        userBubble: userBubble ?? this.userBubble,
        onAccent: onAccent ?? this.onAccent,
      );

  @override
  JarvisPalette lerp(ThemeExtension<JarvisPalette>? other, double t) {
    if (other is! JarvisPalette) return this;
    return JarvisPalette(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      thinking: Color.lerp(thinking, other.thinking, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      userBubble: Color.lerp(userBubble, other.userBubble, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
    );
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

  static const JarvisPalette defaultPalette = JarvisPalette(
    bg: bg,
    surface: surface,
    surfaceRaised: surfaceRaised,
    border: border,
    textPrimary: textPrimary,
    textSecondary: textSecondary,
    accent: accent,
    accentSoft: accentSoft,
    thinking: thinking,
    warning: warning,
    danger: danger,
    userBubble: userBubble,
    onAccent: Color(0xFF08201E),
  );

  static JarvisPalette palette(BuildContext context) =>
      Theme.of(context).extension<JarvisPalette>() ?? defaultPalette;

  static ThemeData dark() => forPreset(JarvisThemePreset.midnightTeal);

  static ThemeData forPreset(JarvisThemePreset preset) {
    final (p, bright) = switch (preset) {
      JarvisThemePreset.midnightTeal => (defaultPalette, Brightness.dark),
      JarvisThemePreset.deepViolet => (
          const JarvisPalette(
            bg: Color(0xFF0D0A14),
            surface: Color(0xFF171324),
            surfaceRaised: Color(0xFF211B33),
            border: Color(0xFF2E2646),
            textPrimary: Color(0xFFF4F1FA),
            textSecondary: Color(0xFFA79EC0),
            accent: Color(0xFFB794F6),
            accentSoft: Color(0xFF2A2044),
            thinking: Color(0xFF63D2FF),
            warning: warning,
            danger: danger,
            userBubble: Color(0xFF2A2142),
            onAccent: Color(0xFF1D0D36),
          ),
          Brightness.dark,
        ),
      JarvisThemePreset.graphiteGold => (
          const JarvisPalette(
            bg: Color(0xFF111214),
            surface: Color(0xFF1A1C20),
            surfaceRaised: Color(0xFF24272D),
            border: Color(0xFF32363E),
            textPrimary: Color(0xFFF5F3EE),
            textSecondary: Color(0xFFA5A19A),
            accent: Color(0xFFE7C16D),
            accentSoft: Color(0xFF332A17),
            thinking: Color(0xFF8FB8DE),
            warning: warning,
            danger: danger,
            userBubble: Color(0xFF2C2922),
            onAccent: Color(0xFF251B04),
          ),
          Brightness.dark,
        ),
      JarvisThemePreset.cleanLight => (
          const JarvisPalette(
            bg: Color(0xFFF4F6F9),
            surface: Color(0xFFFFFFFF),
            surfaceRaised: Color(0xFFECEFF4),
            border: Color(0xFFD5DCE6),
            textPrimary: Color(0xFF141820),
            textSecondary: Color(0xFF535E6E),
            accent: Color(0xFF0D7C72),
            accentSoft: Color(0xFFD8F0ED),
            thinking: Color(0xFF4F5BD5),
            warning: Color(0xFFB46910),
            danger: Color(0xFFC23C32),
            userBubble: Color(0xFFE0EDF7),
            onAccent: Color(0xFFFFFFFF),
          ),
          Brightness.light,
        ),
    };
    final scheme = ColorScheme(
      brightness: bright,
      primary: p.accent,
      onPrimary: p.onAccent,
      secondary: p.thinking,
      onSecondary: bright == Brightness.dark ? p.textPrimary : Colors.white,
      error: p.danger,
      onError: Colors.white,
      surface: p.surface,
      onSurface: p.textPrimary,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: bright,
      colorScheme: scheme,
      extensions: [p],
      scaffoldBackgroundColor: p.bg,
      dividerColor: p.border,
      fontFamily: 'sans-serif',
      appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        foregroundColor: p.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        modalBackgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceRaised,
        hintStyle: TextStyle(color: p.textSecondary, fontSize: 15),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: p.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: p.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: p.accent, width: 1.2),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
    );
  }
}
