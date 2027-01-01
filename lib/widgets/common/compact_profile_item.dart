import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Single reusable compact profile row used across chat headers, people lists,
/// add-people lists, suggestions, nicknames, and follow lists.
///
/// Tapping the item outside its [actions] opens `/$username` by default,
/// or invokes [onTap] if provided.
class CompactProfileItem extends StatelessWidget {
  const CompactProfileItem({
    super.key,
    required this.username,
    this.title,
    this.displayName,
    this.subtitle,
    this.avatarUrl,
    this.avatarRadius = 22,
    this.actions = const [],
    this.onTap,
    this.enabled = true,
    this.dense = false,
    this.padding,
    this.leadingOverride,
  });

  final String username;
  final String? title;
  final String? displayName;
  final String? subtitle;
  final String? avatarUrl;
  final double avatarRadius;
  final List<Widget> actions;
  final VoidCallback? onTap;
  final bool enabled;
  final bool dense;
  final EdgeInsetsGeometry? padding;
  final Widget? leadingOverride;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final resolvedTitle = (title != null && title!.isNotEmpty)
        ? title!
        : ((displayName != null && displayName!.trim().isNotEmpty)
            ? displayName!.trim()
            : username);
    final resolvedPadding = padding ??
        EdgeInsets.symmetric(
          horizontal: dense ? FlexiyoSpacing.s6 : FlexiyoSpacing.s16,
          vertical: dense ? FlexiyoSpacing.s4 : FlexiyoSpacing.s8,
        );

    final row = Padding(
      padding: resolvedPadding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          leadingOverride ??
              UserAvatar(
                username: username,
                avatarUrl: avatarUrl,
                radius: avatarRadius,
              ),
          SizedBox(width: dense ? FlexiyoSpacing.s10 : FlexiyoSpacing.s12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  resolvedTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: dense ? FlexiyoText.sizeSm : FlexiyoText.sizeSm,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize:
                          dense ? FlexiyoText.size2xs : FlexiyoText.sizeXs,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: FlexiyoSpacing.s8),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: actions,
            ),
          ],
        ],
      ),
    );

    final content = enabled ? row : Opacity(opacity: 0.45, child: row);
    if (!enabled) return content;

    return InkWell(
      onTap: onTap ?? () => context.push('/$username'),
      borderRadius: dense ? BorderRadius.circular(FlexiyoRadius.base) : null,
      child: content,
    );
  }
}
