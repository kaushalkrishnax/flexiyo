import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class FlexiyoAppBar extends StatelessWidget implements PreferredSizeWidget {
  const FlexiyoAppBar({
    super.key,
    required this.title,
    this.onBack,
    this.fallbackRoute = '/inbox',
    this.actions,
    this.backgroundColor,
    this.centerTitle = false,
  });

  final String title;
  final VoidCallback? onBack;
  final String fallbackRoute;
  final List<Widget>? actions;
  final Color? backgroundColor;
  final bool centerTitle;

  @override
  Size get preferredSize => const Size.fromHeight(FlexiyoSpacing.s58);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      toolbarHeight: FlexiyoSpacing.s58,
      leadingWidth: FlexiyoSpacing.s48,
      titleSpacing: FlexiyoSpacing.s4,
      backgroundColor: backgroundColor,
      centerTitle: centerTitle,
      title: Text(
        title,
        style: const TextStyle(
          fontSize: FlexiyoText.sizeLg,
          fontWeight: FontWeight.w700,
        ),
      ),
      leading: IconButton(
        icon: const HugeIcon(
          icon: HugeIcons.strokeRoundedArrowLeft02,
          size: 24,
        ),
        tooltip: 'Back',
        onPressed: onBack ??
            () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go(fallbackRoute);
              }
            },
      ),
      actions: actions,
    );
  }
}
