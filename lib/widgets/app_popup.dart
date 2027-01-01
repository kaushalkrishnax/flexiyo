import 'package:flexiyo/core/theme.dart';
import 'package:material_ui/material_ui.dart';

Future<T?> showAppPopup<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool mobileFullScreen = false,
  bool barrierDismissible = true,
  double maxWidth = 520,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: 'Dismiss popup',
    barrierColor:
        Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.72),
    transitionDuration: FlexiyoMotion.popup,
    pageBuilder: (context, animation, secondaryAnimation) {
      final cs = Theme.of(context).colorScheme;
      final size = MediaQuery.sizeOf(context);
      final fullScreen = mobileFullScreen && size.width < 600;
      const horizontalMargin = FlexiyoSpacing.s20;
      final availableWidth =
          (size.width - horizontalMargin * 2).clamp(0.0, maxWidth);
      final minDialogWidth = availableWidth < 320 ? availableWidth : 320.0;
      return SafeArea(
        minimum: fullScreen
            ? EdgeInsets.zero
            : const EdgeInsets.all(horizontalMargin),
        child: Material(
          color: Colors.transparent,
          child: Center(
            child: AnimatedPadding(
              duration: FlexiyoMotion.keyboard,
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: fullScreen ? double.infinity : minDialogWidth,
                  maxWidth: fullScreen ? double.infinity : maxWidth,
                  maxHeight: fullScreen ? double.infinity : size.height * 0.86,
                ),
                child: Material(
                  color: cs.surface,
                  elevation: fullScreen ? 0 : 16,
                  shadowColor: Colors.black.withValues(alpha: 0.28),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      fullScreen ? 0 : FlexiyoRadius.lg,
                    ),
                    side: fullScreen
                        ? BorderSide.none
                        : BorderSide(color: cs.outlineVariant),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: builder(context),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved =
          CurvedAnimation(parent: animation, curve: FlexiyoMotion.easeOut);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween(begin: 0.97, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class AppPopup extends StatelessWidget {
  const AppPopup({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.actions = const [],
    this.footer,
    this.leading,
    this.showCloseButton = true,
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final List<Widget> actions;
  final Widget? footer;
  final Widget? leading;
  final bool showCloseButton;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            FlexiyoSpacing.s20,
            FlexiyoSpacing.s18,
            FlexiyoSpacing.s12,
            FlexiyoSpacing.s14,
          ),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: FlexiyoSpacing.s10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: FlexiyoText.sizeLg,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: FlexiyoSpacing.s4),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: FlexiyoText.sizeXs,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (showCloseButton)
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
        ),
        Flexible(child: child),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.all(FlexiyoSpacing.s16),
            child: footer!,
          )
        else if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(FlexiyoSpacing.s16),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: FlexiyoSpacing.s8,
              runSpacing: FlexiyoSpacing.s8,
              children: actions,
            ),
          ),
      ],
    );
  }
}
