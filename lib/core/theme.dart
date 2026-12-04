import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Material 3 theme configuration for Flexiyo.
class AppTheme {
  AppTheme._();

  static const Color primary = Color(0xFFD11D89);
  static const Color primaryHover = Color(0xFFE91E9F);
  static const Color cyan = Color(0xFF00B4D8);

  // Neutral dark surface hierarchy (aligned with Kritha design system)
  static const Color bgDark = Color(0xFF0B0D10);
  static const Color bgDarkSurface = Color(0xFF111419);
  static const Color bgDarkPrimary = Color(0xFF171A1F);
  static const Color bgDarkElevated = Color(0xFF1E2228);
  static const Color bgDarkHover = Color(0xFF262B32);
  static const Color borderSubtle = Color(0x1AFFFFFF);
  static const Color borderDefault = Color(0xFF3A414A);

  // Neutral light surface hierarchy
  static const Color bgLight = Color(0xFFF8FAFC);
  static const Color bgLightSurface = Color(0xFFFFFFFF);
  static const Color bgLightPrimary = Color(0xFFF1F5F9);
  static const Color bgLightElevated = Color(0xFFE2E8F0);
  static const Color bgLightHover = Color(0xFFCBD5E1);
  static const Color borderLightSubtle = Color(0x1F0F172A);
  static const Color borderLightDefault = Color(0xFF94A3B8);

  /// google_fonts 9 targets the standalone `material_ui` package, so its
  /// [TextTheme] is a different type from the Flutter SDK's. Re-apply the Plus
  /// Jakarta Sans family (and per-weight fallbacks) onto the SDK base theme.
  static TextTheme _plusJakartaSans(TextTheme base) {
    final themed = GoogleFonts.plusJakartaSansTextTheme();
    TextStyle? styled(TextStyle? baseStyle, TextStyle? googleStyle) =>
        baseStyle?.copyWith(
          fontFamily: googleStyle?.fontFamily,
          fontFamilyFallback: googleStyle?.fontFamilyFallback,
        );
    return TextTheme(
      displayLarge: styled(base.displayLarge, themed.displayLarge),
      displayMedium: styled(base.displayMedium, themed.displayMedium),
      displaySmall: styled(base.displaySmall, themed.displaySmall),
      headlineLarge: styled(base.headlineLarge, themed.headlineLarge),
      headlineMedium: styled(base.headlineMedium, themed.headlineMedium),
      headlineSmall: styled(base.headlineSmall, themed.headlineSmall),
      titleLarge: styled(base.titleLarge, themed.titleLarge),
      titleMedium: styled(base.titleMedium, themed.titleMedium),
      titleSmall: styled(base.titleSmall, themed.titleSmall),
      bodyLarge: styled(base.bodyLarge, themed.bodyLarge),
      bodyMedium: styled(base.bodyMedium, themed.bodyMedium),
      bodySmall: styled(base.bodySmall, themed.bodySmall),
      labelLarge: styled(base.labelLarge, themed.labelLarge),
      labelMedium: styled(base.labelMedium, themed.labelMedium),
      labelSmall: styled(base.labelSmall, themed.labelSmall),
    );
  }

  static ThemeData get lightTheme {
    const colorScheme = ColorScheme(
      brightness: Brightness.light,
      primary: primary,
      onPrimary: Colors.white,
      primaryContainer: bgLightElevated,
      onPrimaryContainer: Color(0xFF0F172A),
      secondary: cyan,
      onSecondary: Colors.white,
      secondaryContainer: bgLightPrimary,
      onSecondaryContainer: Color(0xFF334155),
      surface: bgLightSurface,
      onSurface: Color(0xFF0F172A),
      onSurfaceVariant: Color(0xFF64748B),
      surfaceContainerLowest: bgLightSurface,
      surfaceContainerLow: bgLight,
      surfaceContainer: bgLightPrimary,
      surfaceContainerHigh: bgLightElevated,
      surfaceContainerHighest: bgLightHover,
      outline: borderLightDefault,
      outlineVariant: borderLightSubtle,
      error: Color(0xFFDC2626),
      onError: Colors.white,
      errorContainer: bgLightPrimary,
      onErrorContainer: Color(0xFFDC2626),
      surfaceTint: Colors.transparent,
    );
    return ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: bgLight,
      colorScheme: colorScheme,
      textTheme: _plusJakartaSans(
        ThemeData(useMaterial3: true, colorScheme: colorScheme).textTheme,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: bgLight,
        foregroundColor: Color(0xFF0F172A),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bgLightPrimary,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderLightSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderLightSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.error, width: 1),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.error, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          backgroundColor: primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: borderLightSubtle),
        ),
        color: bgLightSurface,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: bgLightSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: borderLightSubtle),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: bgLightSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: bgLightSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: borderLightSubtle),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: bgLightElevated,
        contentTextStyle: const TextStyle(color: Color(0xFF0F172A)),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: const DividerThemeData(
        color: borderLightSubtle,
        thickness: 0.5,
        space: 0,
      ),
    );
  }

  static ThemeData get darkTheme {
    const colorScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: primary,
      onPrimary: Colors.white,
      primaryContainer: bgDarkElevated,
      onPrimaryContainer: Color(0xFFF4F7FA),
      secondary: cyan,
      onSecondary: bgDark,
      secondaryContainer: bgDarkPrimary,
      onSecondaryContainer: Color(0xFFD7DDE5),
      surface: bgDarkSurface,
      onSurface: Color(0xFFF4F7FA),
      onSurfaceVariant: Color(0xFF9299A3),
      surfaceContainerLowest: bgDark,
      surfaceContainerLow: bgDarkSurface,
      surfaceContainer: bgDarkPrimary,
      surfaceContainerHigh: bgDarkElevated,
      surfaceContainerHighest: bgDarkHover,
      outline: borderDefault,
      outlineVariant: borderSubtle,
      error: Color(0xFFFF453A),
      onError: Colors.white,
      errorContainer: bgDarkElevated,
      onErrorContainer: Color(0xFFFF453A),
      surfaceTint: Colors.transparent,
    );
    return ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: bgDark,
      colorScheme: colorScheme,
      textTheme: _plusJakartaSans(
        ThemeData(useMaterial3: true, colorScheme: colorScheme).textTheme,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: bgDark,
        foregroundColor: Color(0xFFF4F7FA),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bgDarkPrimary,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.error, width: 1),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.error, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          backgroundColor: primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: borderSubtle),
        ),
        color: bgDarkSurface,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: bgDarkElevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: borderSubtle),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: bgDarkSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: bgDarkElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: borderSubtle),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: bgDarkHover,
        contentTextStyle: const TextStyle(color: Color(0xFFF4F7FA)),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: const DividerThemeData(
        color: borderSubtle,
        thickness: 0.5,
        space: 0,
      ),
    );
  }

  /// Bubble shape for outgoing messages.
  static const RoundedRectangleBorder outgoingBubbleShape =
      RoundedRectangleBorder(
    borderRadius: BorderRadius.only(
      topLeft: Radius.circular(18),
      topRight: Radius.circular(18),
      bottomLeft: Radius.circular(18),
      bottomRight: Radius.circular(4),
    ),
  );

  /// Bubble shape for incoming messages.
  static const RoundedRectangleBorder incomingBubbleShape =
      RoundedRectangleBorder(
    borderRadius: BorderRadius.only(
      topLeft: Radius.circular(4),
      topRight: Radius.circular(18),
      bottomLeft: Radius.circular(18),
      bottomRight: Radius.circular(18),
    ),
  );
}
