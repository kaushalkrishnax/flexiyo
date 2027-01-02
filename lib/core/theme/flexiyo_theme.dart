import 'package:flexiyo/core/theme/app_theme_preset.dart';
import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

class FlexiyoThemeExtension extends ThemeExtension<FlexiyoThemeExtension> {
  const FlexiyoThemeExtension({
    required this.preset,
    required this.gradientStart,
    required this.gradientEnd,
    required this.accent,
  });

  final AppThemePreset preset;
  final Color gradientStart;
  final Color gradientEnd;
  final Color accent;

  @override
  FlexiyoThemeExtension copyWith({
    AppThemePreset? preset,
    Color? gradientStart,
    Color? gradientEnd,
    Color? accent,
  }) {
    return FlexiyoThemeExtension(
      preset: preset ?? this.preset,
      gradientStart: gradientStart ?? this.gradientStart,
      gradientEnd: gradientEnd ?? this.gradientEnd,
      accent: accent ?? this.accent,
    );
  }

  @override
  FlexiyoThemeExtension lerp(
    covariant ThemeExtension<FlexiyoThemeExtension>? other,
    double t,
  ) {
    if (other is! FlexiyoThemeExtension) return this;
    return FlexiyoThemeExtension(
      preset: t < 0.5 ? preset : other.preset,
      gradientStart: Color.lerp(gradientStart, other.gradientStart, t)!,
      gradientEnd: Color.lerp(gradientEnd, other.gradientEnd, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
    );
  }
}

class AppTheme {
  AppTheme._();

  static const Color primary = FlexiyoColors.primary;
  static const Color primaryHover = FlexiyoColors.primaryHover;
  static const Color cyan = FlexiyoColors.cyan;

  static const Color bgDark = FlexiyoColors.bgDark;
  static const Color bgDarkSurface = FlexiyoColors.bgDarkSurface;
  static const Color bgDarkPrimary = FlexiyoColors.bgDarkPrimary;
  static const Color bgDarkElevated = FlexiyoColors.bgDarkElevated;
  static const Color bgDarkHover = FlexiyoColors.bgDarkHover;
  static const Color borderSubtle = FlexiyoColors.borderSubtle;
  static const Color borderDefault = FlexiyoColors.borderDefault;

  static const Color bgLight = FlexiyoColors.bgLight;
  static const Color bgLightSurface = FlexiyoColors.bgLightSurface;
  static const Color bgLightPrimary = FlexiyoColors.bgLightPrimary;
  static const Color bgLightElevated = FlexiyoColors.bgLightElevated;
  static const Color bgLightHover = FlexiyoColors.bgLightHover;
  static const Color borderLightSubtle = FlexiyoColors.borderLightSubtle;
  static const Color borderLightDefault = FlexiyoColors.borderLightDefault;

  static TextTheme _googleTextTheme(String fontFamily) {
    return switch (fontFamily) {
      'Space Grotesk' => GoogleFonts.spaceGroteskTextTheme(),
      'Outfit' => GoogleFonts.outfitTextTheme(),
      'Chakra Petch' => GoogleFonts.chakraPetchTextTheme(),
      'Pixelify Sans' => GoogleFonts.pixelifySansTextTheme(),
      'Quicksand' => GoogleFonts.quicksandTextTheme(),
      'DM Sans' => GoogleFonts.dmSansTextTheme(),
      'Nunito' => GoogleFonts.nunitoTextTheme(),
      'Lora' => GoogleFonts.loraTextTheme(),
      'JetBrains Mono' => GoogleFonts.jetBrainsMonoTextTheme(),
      _ => GoogleFonts.plusJakartaSansTextTheme(),
    };
  }

  static TextTheme _applyFontFamily(String fontFamily, TextTheme base) {
    final themed = _googleTextTheme(fontFamily);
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

  static ThemeData _buildTheme({
    required AppThemePreset preset,
    required ColorScheme colorScheme,
    required Color scaffoldBg,
    required Color appBarFg,
    required Color inputFill,
    required Color inputBorder,
    required Color cardBg,
    required Color dialogBg,
    required Color sheetBg,
    required Color snackBg,
    required Color snackFg,
  }) {
    OutlineInputBorder outline(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(FlexiyoRadius.base),
          borderSide: BorderSide(color: color, width: width),
        );

    final baseText =
        ThemeData(useMaterial3: true, colorScheme: colorScheme).textTheme;

    return ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: scaffoldBg,
      colorScheme: colorScheme,
      hoverColor: colorScheme.onSurface.withValues(alpha: 0.05),
      focusColor: Colors.transparent,
      highlightColor: colorScheme.onSurface.withValues(alpha: 0.06),
      splashColor: colorScheme.onSurface.withValues(alpha: 0.08),
      textTheme: _applyFontFamily(preset.fontFamily, baseText),
      extensions: [
        FlexiyoThemeExtension(
          preset: preset,
          gradientStart: preset.gradientStart,
          gradientEnd: preset.gradientEnd,
          accent: colorScheme.primary,
        ),
      ],
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        foregroundColor: appBarFg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: inputFill,
        border: outline(inputBorder),
        enabledBorder: outline(inputBorder),
        focusedBorder: outline(colorScheme.primary, 1.5),
        errorBorder: outline(colorScheme.error, 1),
        focusedErrorBorder: outline(colorScheme.error, 1.5),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: FlexiyoSpacing.s14,
          vertical: FlexiyoSpacing.s14,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          shape: const StadiumBorder(),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          shape: const StadiumBorder(),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colorScheme.primary,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.primary,
          side: BorderSide(color: inputBorder),
          shape: const StadiumBorder(),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return colorScheme.onPrimary;
          }
          return colorScheme.onSurfaceVariant;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return colorScheme.primary;
          }
          return colorScheme.surfaceContainerHighest;
        }),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FlexiyoRadius.md),
          side: BorderSide(color: inputBorder),
        ),
        color: cardBg,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dialogBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FlexiyoRadius.lg),
          side: BorderSide(color: inputBorder),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: sheetBg,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(FlexiyoRadius.lg),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: dialogBg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: inputBorder),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor:
            colorScheme.surfaceContainerHighest.withValues(alpha: 0.92),
        contentTextStyle: TextStyle(
          color: colorScheme.onSurface,
          fontSize: 15.5,
          fontWeight: FontWeight.w600,
        ),
        behavior: SnackBarBehavior.floating,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FlexiyoRadius.md),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: inputBorder,
        thickness: 0.5,
        space: 0,
      ),
    );
  }

  static Color _contrastOn(Color bg) =>
      ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
          ? Colors.white
          : const Color(0xFF0F172A);

  static ThemeData buildLightTheme(AppThemePreset preset) {
    final onPrimary = _contrastOn(preset.accent);
    final onSecondary = _contrastOn(preset.secondary);
    final colorScheme = ColorScheme(
      brightness: Brightness.light,
      primary: preset.accent,
      onPrimary: onPrimary,
      primaryContainer: FlexiyoColors.bgLightElevated,
      onPrimaryContainer: FlexiyoColors.textLightPrimary,
      secondary: preset.secondary,
      onSecondary: onSecondary,
      secondaryContainer: FlexiyoColors.bgLightPrimary,
      onSecondaryContainer: FlexiyoColors.textLightSecondary,
      surface: FlexiyoColors.bgLightSurface,
      onSurface: FlexiyoColors.textLightPrimary,
      onSurfaceVariant: FlexiyoColors.textLightMuted,
      surfaceContainerLowest: FlexiyoColors.bgLightSurface,
      surfaceContainerLow: FlexiyoColors.bgLight,
      surfaceContainer: FlexiyoColors.bgLightPrimary,
      surfaceContainerHigh: FlexiyoColors.bgLightElevated,
      surfaceContainerHighest: FlexiyoColors.bgLightHover,
      outline: FlexiyoColors.borderLightDefault,
      outlineVariant: FlexiyoColors.borderLightSubtle,
      error: FlexiyoColors.errorLight,
      onError: Colors.white,
      errorContainer: FlexiyoColors.bgLightPrimary,
      onErrorContainer: FlexiyoColors.errorLight,
      surfaceTint: Colors.transparent,
    );
    return _buildTheme(
      preset: preset,
      colorScheme: colorScheme,
      scaffoldBg: FlexiyoColors.bgLight,
      appBarFg: FlexiyoColors.textLightPrimary,
      inputFill: FlexiyoColors.bgLightPrimary,
      inputBorder: FlexiyoColors.borderLightSubtle,
      cardBg: FlexiyoColors.bgLightSurface,
      dialogBg: FlexiyoColors.bgLightSurface,
      sheetBg: FlexiyoColors.bgLightSurface,
      snackBg: FlexiyoColors.bgLightElevated,
      snackFg: FlexiyoColors.textLightPrimary,
    );
  }

  static ThemeData buildDarkTheme(AppThemePreset preset) {
    final onPrimary = _contrastOn(preset.darkAccent);
    final onSecondary = _contrastOn(preset.secondary);
    final colorScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: preset.darkAccent,
      onPrimary: onPrimary,
      primaryContainer: FlexiyoColors.bgDarkElevated,
      onPrimaryContainer: FlexiyoColors.textDarkPrimary,
      secondary: preset.secondary,
      onSecondary: onSecondary,
      secondaryContainer: FlexiyoColors.bgDarkPrimary,
      onSecondaryContainer: FlexiyoColors.textDarkSecondary,
      surface: FlexiyoColors.bgDarkSurface,
      onSurface: FlexiyoColors.textDarkPrimary,
      onSurfaceVariant: FlexiyoColors.textDarkMuted,
      surfaceContainerLowest: FlexiyoColors.bgDark,
      surfaceContainerLow: FlexiyoColors.bgDarkSurface,
      surfaceContainer: FlexiyoColors.bgDarkPrimary,
      surfaceContainerHigh: FlexiyoColors.bgDarkElevated,
      surfaceContainerHighest: FlexiyoColors.bgDarkHover,
      outline: FlexiyoColors.borderDefault,
      outlineVariant: FlexiyoColors.borderSubtle,
      error: FlexiyoColors.errorDark,
      onError: Colors.white,
      errorContainer: FlexiyoColors.bgDarkElevated,
      onErrorContainer: FlexiyoColors.errorDark,
      surfaceTint: Colors.transparent,
    );
    return _buildTheme(
      preset: preset,
      colorScheme: colorScheme,
      scaffoldBg: FlexiyoColors.bgDark,
      appBarFg: FlexiyoColors.textDarkPrimary,
      inputFill: FlexiyoColors.bgDarkPrimary,
      inputBorder: FlexiyoColors.borderSubtle,
      cardBg: FlexiyoColors.bgDarkSurface,
      dialogBg: FlexiyoColors.bgDarkElevated,
      sheetBg: FlexiyoColors.bgDarkSurface,
      snackBg: FlexiyoColors.bgDarkHover,
      snackFg: FlexiyoColors.textDarkPrimary,
    );
  }

  static ThemeData get lightTheme =>
      buildLightTheme(AppThemePreset.defaultPreset);

  static ThemeData get darkTheme =>
      buildDarkTheme(AppThemePreset.defaultPreset);

  static const RoundedRectangleBorder outgoingBubbleShape =
      RoundedRectangleBorder(
    borderRadius: BorderRadius.only(
      topLeft: Radius.circular(18),
      topRight: Radius.circular(18),
      bottomLeft: Radius.circular(18),
      bottomRight: Radius.circular(4),
    ),
  );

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
