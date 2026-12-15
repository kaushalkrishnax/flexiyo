import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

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

  // Reapplies Plus Jakarta Sans onto the Flutter SDK TextTheme.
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

  static ThemeData _buildTheme({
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

    return ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: scaffoldBg,
      colorScheme: colorScheme,
      textTheme: _plusJakartaSans(
        ThemeData(useMaterial3: true, colorScheme: colorScheme).textTheme,
      ),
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
        focusedBorder: outline(primary, 1.5),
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
          backgroundColor: primary,
          foregroundColor: Colors.white,
          shape: const StadiumBorder(),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          shape: const StadiumBorder(),
        ),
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
        backgroundColor: snackBg,
        contentTextStyle: TextStyle(color: snackFg),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FlexiyoRadius.base),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: inputBorder,
        thickness: 0.5,
        space: 0,
      ),
    );
  }

  static ThemeData get lightTheme {
    const colorScheme = ColorScheme(
      brightness: Brightness.light,
      primary: primary,
      onPrimary: Colors.white,
      primaryContainer: bgLightElevated,
      onPrimaryContainer: FlexiyoColors.textLightPrimary,
      secondary: cyan,
      onSecondary: Colors.white,
      secondaryContainer: bgLightPrimary,
      onSecondaryContainer: FlexiyoColors.textLightSecondary,
      surface: bgLightSurface,
      onSurface: FlexiyoColors.textLightPrimary,
      onSurfaceVariant: FlexiyoColors.textLightMuted,
      surfaceContainerLowest: bgLightSurface,
      surfaceContainerLow: bgLight,
      surfaceContainer: bgLightPrimary,
      surfaceContainerHigh: bgLightElevated,
      surfaceContainerHighest: bgLightHover,
      outline: borderLightDefault,
      outlineVariant: borderLightSubtle,
      error: FlexiyoColors.errorLight,
      onError: Colors.white,
      errorContainer: bgLightPrimary,
      onErrorContainer: FlexiyoColors.errorLight,
      surfaceTint: Colors.transparent,
    );
    return _buildTheme(
      colorScheme: colorScheme,
      scaffoldBg: bgLight,
      appBarFg: FlexiyoColors.textLightPrimary,
      inputFill: bgLightPrimary,
      inputBorder: borderLightSubtle,
      cardBg: bgLightSurface,
      dialogBg: bgLightSurface,
      sheetBg: bgLightSurface,
      snackBg: bgLightElevated,
      snackFg: FlexiyoColors.textLightPrimary,
    );
  }

  static ThemeData get darkTheme {
    const colorScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: primary,
      onPrimary: Colors.white,
      primaryContainer: bgDarkElevated,
      onPrimaryContainer: FlexiyoColors.textDarkPrimary,
      secondary: cyan,
      onSecondary: bgDark,
      secondaryContainer: bgDarkPrimary,
      onSecondaryContainer: FlexiyoColors.textDarkSecondary,
      surface: bgDarkSurface,
      onSurface: FlexiyoColors.textDarkPrimary,
      onSurfaceVariant: FlexiyoColors.textDarkMuted,
      surfaceContainerLowest: bgDark,
      surfaceContainerLow: bgDarkSurface,
      surfaceContainer: bgDarkPrimary,
      surfaceContainerHigh: bgDarkElevated,
      surfaceContainerHighest: bgDarkHover,
      outline: borderDefault,
      outlineVariant: borderSubtle,
      error: FlexiyoColors.errorDark,
      onError: Colors.white,
      errorContainer: bgDarkElevated,
      onErrorContainer: FlexiyoColors.errorDark,
      surfaceTint: Colors.transparent,
    );
    return _buildTheme(
      colorScheme: colorScheme,
      scaffoldBg: bgDark,
      appBarFg: FlexiyoColors.textDarkPrimary,
      inputFill: bgDarkPrimary,
      inputBorder: borderSubtle,
      cardBg: bgDarkSurface,
      dialogBg: bgDarkElevated,
      sheetBg: bgDarkSurface,
      snackBg: bgDarkHover,
      snackFg: FlexiyoColors.textDarkPrimary,
    );
  }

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
