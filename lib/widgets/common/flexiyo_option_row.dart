import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/widgets/common/flexiyo_gap.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class FlexiyoOptionRow<T> extends StatelessWidget {
  const FlexiyoOptionRow({
    super.key,
    required this.value,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.selected = false,
    this.enabled = true,
    this.onTap,
  });

  final T value;
  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool selected;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? cs.primaryContainer.withValues(alpha: 0.45)
          : cs.surfaceContainerHighest.withValues(alpha: 0.4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FlexiyoRadius.base),
        side: BorderSide(
          color: selected ? cs.primary : cs.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(FlexiyoRadius.base),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FlexiyoSpacing.s12,
            vertical: FlexiyoSpacing.s10,
          ),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const FlexiyoGap.h(FlexiyoSpacing.s10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: FlexiyoText.sizeMd,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const FlexiyoGap.v(FlexiyoSpacing.s2),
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
              const FlexiyoGap.h(FlexiyoSpacing.s8),
              trailing ??
                  HugeIcon(
                    icon: selected
                        ? HugeIcons.strokeRoundedCheckmarkCircle02
                        : HugeIcons.strokeRoundedCircle,
                    color: selected ? cs.primary : cs.outline,
                    size: 20,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class FlexiyoOptionGroup<T> extends StatelessWidget {
  const FlexiyoOptionGroup({
    super.key,
    required this.children,
    this.spacing = FlexiyoSpacing.s8,
  });

  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < children.length; i++) ...[
          children[i],
          if (i < children.length - 1) FlexiyoGap.v(spacing),
        ],
      ],
    );
  }
}
