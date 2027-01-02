import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Compact rectangular-rounded action button matching the theme's primary/secondary tokens.
/// Used for `Follow`, `Message`, `Copy`, and similar inline row actions.
class FlexiyoActionButton extends StatelessWidget {
  const FlexiyoActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isPrimary = false,
    this.minWidth = 0,
  });

  const FlexiyoActionButton.primary({
    super.key,
    required this.label,
    required this.onPressed,
    this.minWidth = 76,
  }) : isPrimary = true;

  const FlexiyoActionButton.secondary({
    super.key,
    required this.label,
    required this.onPressed,
    this.minWidth = 0,
  }) : isPrimary = false;

  final String label;
  final VoidCallback? onPressed;
  final bool isPrimary;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = isPrimary ? cs.primary : cs.surfaceContainerHighest;
    final fg = isPrimary ? cs.onPrimary : cs.onSurface;

    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        disabledBackgroundColor: bg.withValues(alpha: 0.45),
        disabledForegroundColor: fg.withValues(alpha: 0.6),
        padding: const EdgeInsets.symmetric(
          horizontal: FlexiyoSpacing.s14,
          vertical: FlexiyoSpacing.s6,
        ),
        minimumSize: Size(minWidth, FlexiyoHeight.compact),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FlexiyoRadius.sm),
        ),
        textStyle: const TextStyle(
          fontSize: FlexiyoText.sizeXs,
          fontWeight: FontWeight.w600,
        ),
      ),
      child: Text(label),
    );
  }
}
