import 'package:material_ui/material_ui.dart';

abstract final class FlexiyoColors {
  static const Color primary = Color(0xFFD11D89);
  static const Color primaryHover = Color(0xFFE91E9F);
  static const Color cyan = Color(0xFF00B4D8);

  static const Color bgDark = Color(0xFF0B0D10);
  static const Color bgDarkSurface = Color(0xFF111419);
  static const Color bgDarkPrimary = Color(0xFF171A1F);
  static const Color bgDarkElevated = Color(0xFF1E2228);
  static const Color bgDarkHover = Color(0xFF262B32);
  static const Color borderSubtle = Color(0x1AFFFFFF);
  static const Color borderDefault = Color(0xFF3A414A);
  static const Color textDarkPrimary = Color(0xFFF4F7FA);
  static const Color textDarkSecondary = Color(0xFFD7DDE5);
  static const Color textDarkMuted = Color(0xFF9299A3);
  static const Color errorDark = Color(0xFFFF453A);

  static const Color bgLight = Color(0xFFFAFBFD);
  static const Color bgLightSurface = Color(0xFFFFFFFF);
  static const Color bgLightPrimary = Color(0xFFF4F6F9);
  static const Color bgLightElevated = Color(0xFFECEFF4);
  static const Color bgLightHover = Color(0xFFE4E8EF);
  static const Color borderLightSubtle = Color(0x140F172A);
  static const Color borderLightDefault = Color(0xFFCBD5E1);
  static const Color textLightPrimary = Color(0xFF0F172A);
  static const Color textLightSecondary = Color(0xFF334155);
  static const Color textLightMuted = Color(0xFF64748B);
  static const Color errorLight = Color(0xFFDC2626);
}

abstract final class FlexiyoRadius {
  static const double xs = 4.0;
  static const double xs2 = 6.0;
  static const double sm = 8.0;
  static const double base = 12.0;
  static const double md = 16.0;
  static const double lg = 20.0;
  static const double xl = 24.0;
  static const double xl2 = 28.0;
  static const double full = 100.0;
}

abstract final class FlexiyoSpacing {
  static const double s1 = 1.0;
  static const double s2 = 2.0;
  static const double s3 = 3.0;
  static const double s4 = 4.0;
  static const double s5 = 5.0;
  static const double s6 = 6.0;
  static const double s7 = 7.0;
  static const double s8 = 8.0;
  static const double s10 = 10.0;
  static const double s12 = 12.0;
  static const double s14 = 14.0;
  static const double s16 = 16.0;
  static const double s18 = 18.0;
  static const double s20 = 20.0;
  static const double s24 = 24.0;
  static const double s28 = 28.0;
  static const double s32 = 32.0;
  static const double s36 = 36.0;
  static const double s40 = 40.0;
  static const double s48 = 48.0;
  static const double s58 = 58.0;
}

abstract final class FlexiyoHeight {
  static const double compact = 32.0;
  static const double sm = 36.0;
  static const double md = 44.0;
  static const double lg = 50.0;
}

abstract final class FlexiyoText {
  static const double size3xs = 10.0;
  static const double size2xs = 12.0;
  static const double sizeXs = 13.0;
  static const double sizeSm = 15.0;
  static const double sizeBase = 17.0;
  static const double sizeMd = 18.0;
  static const double sizeLg = 20.0;
  static const double sizeXl = 22.0;
  static const double size4xl = 32.0;
}

abstract final class FlexiyoMotion {
  static const Duration popup = Duration(milliseconds: 180);
  static const Duration keyboard = Duration(milliseconds: 180);
  static const Curve easeOut = Curves.easeOut;
}
