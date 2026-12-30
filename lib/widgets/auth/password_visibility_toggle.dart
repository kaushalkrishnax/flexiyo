import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class PasswordVisibilityToggle extends StatelessWidget {
  const PasswordVisibilityToggle({
    super.key,
    required this.obscure,
    required this.onPressed,
  });

  final bool obscure;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      icon: HugeIcon(
        icon: obscure
            ? HugeIcons.strokeRoundedViewOff
            : HugeIcons.strokeRoundedView,
        size: 20,
        color: isDark ? Colors.white54 : Colors.black54,
      ),
      onPressed: onPressed,
    );
  }
}
