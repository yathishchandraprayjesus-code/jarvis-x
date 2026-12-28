import 'package:material_ui/material_ui.dart';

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

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      surface: surface,
      primary: accent,
      secondary: thinking,
      error: danger,
      onSurface: textPrimary,
      onPrimary: Color(0xFF08201E),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      dividerColor: border,
      fontFamily: 'sans-serif',
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surface,
        modalBackgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceRaised,
        hintStyle: const TextStyle(color: textSecondary, fontSize: 15),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: const BorderSide(color: accent, width: 1.2),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
    );
  }
}
