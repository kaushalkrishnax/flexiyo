import 'package:material_ui/material_ui.dart';

class FlexiyoBreakpoints {
  const FlexiyoBreakpoints._();

  static const double compactMax = 740.0;
  static const double expandedMin = 1100.0;

  static bool isCompactWidth(double width) => width < compactMax;
  static bool isMediumWidth(double width) =>
      width >= compactMax && width < expandedMin;
  static bool isExpandedWidth(double width) => width >= expandedMin;
  static bool isWideWidth(double width) => width >= compactMax;

  static bool isCompact(BuildContext context) =>
      isCompactWidth(MediaQuery.sizeOf(context).width);
  static bool isMedium(BuildContext context) =>
      isMediumWidth(MediaQuery.sizeOf(context).width);
  static bool isExpanded(BuildContext context) =>
      isExpandedWidth(MediaQuery.sizeOf(context).width);
  static bool isWide(BuildContext context) =>
      isWideWidth(MediaQuery.sizeOf(context).width);
}

class ResponsiveCenter extends StatelessWidget {
  const ResponsiveCenter({
    super.key,
    required this.child,
    this.maxWidth = 720,
    this.alignment = Alignment.topCenter,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final double maxWidth;
  final AlignmentGeometry alignment;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (FlexiyoBreakpoints.isCompactWidth(width)) {
      return child;
    }
    return Align(
      alignment: alignment,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: padding == EdgeInsets.zero
            ? child
            : Padding(padding: padding, child: child),
      ),
    );
  }
}
