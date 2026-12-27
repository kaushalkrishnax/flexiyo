import 'dart:math' as math;

import 'package:flexiyo/core/emoji_reactions.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/chat/emoji_reactions_drawer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';

class MessageContextOverlay {
  MessageContextOverlay._();

  static Future<void> show(
    BuildContext context, {
    required bool isMine,
    required Message message,
    required String? currentReaction,
    required Rect bubbleRect,
    required Rect messagesAreaBounds,
    required VoidCallback onReply,
    VoidCallback? onEdit,
    VoidCallback? onCopy,
    VoidCallback? onForward,
    VoidCallback? onPin,
    VoidCallback? onUnsend,
    required VoidCallback onDeleteForMe,
    required ValueChanged<String> onReact,
  }) async {
    while (true) {
      if (!context.mounted) return;
      final action = await showGeneralDialog<_OverlayResult>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss message menu',
        barrierColor: Colors.black.withValues(alpha: 0.45),
        transitionDuration: const Duration(milliseconds: 180),
        requestFocus: false,
        pageBuilder: (ctx, animation, secondaryAnimation) {
          return _MessageOverlayBody(
            isMine: isMine,
            message: message,
            currentReaction: currentReaction,
            bubbleRect: bubbleRect,
            bounds: messagesAreaBounds,
            onEditAvailable: onEdit != null,
            onCopyAvailable: onCopy != null,
            onForwardAvailable: onForward != null,
            onPinAvailable: onPin != null,
            onUnsendAvailable: onUnsend != null,
          );
        },
        transitionBuilder: (ctx, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      );

      if (action == null) return;
      if (action.openDrawer) {
        if (!context.mounted) return;
        final picked = await EmojiReactionsDrawer.show(
          context,
          selectedEmoji: currentReaction,
        );
        if (picked != null) {
          onReact(picked);
          return;
        }
        continue;
      }

      if (action.emoji != null) {
        EmojiReactionsDrawer.recordRecent(action.emoji!);
        onReact(action.emoji!);
        return;
      }

      switch (action.menuId) {
        case 'reply':
          onReply();
        case 'edit':
          onEdit?.call();
        case 'copy':
          onCopy?.call();
        case 'forward':
          onForward?.call();
        case 'pin':
          onPin?.call();
        case 'delete':
          onDeleteForMe();
        case 'unsend':
          onUnsend?.call();
      }
      return;
    }
  }
}

class _OverlayResult {
  const _OverlayResult({this.menuId, this.emoji, this.openDrawer = false});

  final String? menuId;
  final String? emoji;
  final bool openDrawer;
}

class _MessageOverlayBody extends StatelessWidget {
  const _MessageOverlayBody({
    required this.isMine,
    required this.message,
    required this.currentReaction,
    required this.bubbleRect,
    required this.bounds,
    required this.onEditAvailable,
    required this.onCopyAvailable,
    required this.onForwardAvailable,
    required this.onPinAvailable,
    required this.onUnsendAvailable,
  });

  final bool isMine;
  final Message message;
  final String? currentReaction;
  final Rect bubbleRect;
  final Rect bounds;
  final bool onEditAvailable;
  final bool onCopyAvailable;
  final bool onForwardAvailable;
  final bool onPinAvailable;
  final bool onUnsendAvailable;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceBg =
        isDark ? const Color(0xFF171A1F) : const Color(0xFFF1F5F9);
    final borderColor =
        isDark ? const Color(0x1AFFFFFF) : const Color(0x1F0F172A);
    final primaryColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final mutedColor =
        isDark ? const Color(0xFF8B98A5) : const Color(0xFF64748B);
    final errorColor =
        isDark ? const Color(0xFFFF453A) : const Color(0xFFDC2626);

    final items = <FlexiyoContextMenuItem>[
      const FlexiyoContextMenuItem(
        id: 'reply',
        label: 'Reply',
        icon: HugeIcons.strokeRoundedReply,
      ),
      if (onEditAvailable)
        const FlexiyoContextMenuItem(
          id: 'edit',
          label: 'Edit',
          icon: HugeIcons.strokeRoundedEdit03,
        ),
      if (onCopyAvailable)
        const FlexiyoContextMenuItem(
          id: 'copy',
          label: 'Copy',
          icon: HugeIcons.strokeRoundedCopy01,
        ),
      if (onForwardAvailable)
        const FlexiyoContextMenuItem(
          id: 'forward',
          label: 'Forward',
          icon: HugeIcons.strokeRoundedSent,
        ),
      if (onPinAvailable)
        FlexiyoContextMenuItem(
          id: 'pin',
          label: message.isPinned ? 'Unpin' : 'Pin',
          icon: HugeIcons.strokeRoundedPin,
        ),
      const FlexiyoContextMenuItem(
        id: 'delete',
        label: 'Delete for you',
        icon: HugeIcons.strokeRoundedDelete01,
      ),
      if (onUnsendAvailable)
        const FlexiyoContextMenuItem(
          id: 'unsend',
          label: 'Unsend',
          icon: HugeIcons.strokeRoundedCircleArrowMoveUpLeft,
          destructive: true,
        ),
    ];

    const double margin = 12.0;
    final double menuWidth = computeFlexiyoContextMenuWidth(
      context,
      items: items,
      availableWidth: math.max(0.0, bounds.width - margin * 2),
      maxWidth: 320.0,
      fontSize: 16.0,
      iconColumn: 24.0,
      iconGap: 16.0,
      horizontalPadding: 20.0,
    );
    const double headerHeight = 42.0;
    const double rowHeight = 48.0;
    const double edgeInset = 8.0;
    final double menuHeight =
        headerHeight + items.length * rowHeight + edgeInset + 2;

    const double pillWidth = 310.0;
    const double pillHeight = 52.0;
    const double pillGap = 8.0;

    final minX = bounds.left + margin;
    final maxMenuX = math.max(minX, bounds.right - menuWidth - margin);
    final double menuLeft =
        isMine ? maxMenuX : math.max(minX, math.min(bubbleRect.left, maxMenuX));

    final maxPillX = math.max(minX, bounds.right - pillWidth - margin);
    final double pillLeft =
        isMine ? maxPillX : math.max(minX, math.min(bubbleRect.left, maxPillX));

    final minMenuTop = bounds.top + margin + pillHeight + pillGap;
    final maxBottom = bounds.bottom - margin;

    double menuTop = bubbleRect.bottom + 8;
    if (menuTop + menuHeight > maxBottom) {
      menuTop = maxBottom - menuHeight;
    }
    if (menuTop < minMenuTop) {
      menuTop = minMenuTop;
    }

    final double pillTop = menuTop - pillGap - pillHeight;

    final timeLabel = DateFormat('h:mm a').format(message.createdAt.toLocal());

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).pop(),
          ),
        ),
        Positioned(
          left: pillLeft,
          top: pillTop,
          width: math.min(pillWidth, bounds.width - margin * 2),
          height: pillHeight,
          child: _ReactionsPillBar(
            currentReaction: currentReaction,
            surfaceBg: surfaceBg,
            borderColor: borderColor,
            plusColor: mutedColor,
            isDark: isDark,
          ),
        ),
        Positioned(
          left: menuLeft,
          top: menuTop,
          width: menuWidth,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: surfaceBg,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: borderColor),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
                  offset: const Offset(0, 10),
                  blurRadius: 24,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                      child: Text(
                        timeLabel,
                        style: TextStyle(
                          color: mutedColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    for (var i = 0; i < items.length; i++)
                      _MenuRow(
                        item: items[i],
                        bottomInset: i == items.length - 1 ? edgeInset : 0,
                        primaryColor: primaryColor,
                        mutedColor: mutedColor,
                        errorColor: errorColor,
                        isDark: isDark,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ReactionsPillBar extends StatelessWidget {
  const _ReactionsPillBar({
    required this.currentReaction,
    required this.surfaceBg,
    required this.borderColor,
    required this.plusColor,
    required this.isDark,
  });

  final String? currentReaction;
  final Color surfaceBg;
  final Color borderColor;
  final Color plusColor;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final selectedBg = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.black.withValues(alpha: 0.10);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: surfaceBg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.40 : 0.12),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final emoji in EmojiReactionData.yourReactions)
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => Navigator.of(context).pop(
                    _OverlayResult(emoji: emoji),
                  ),
                  child: Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: emoji == currentReaction
                        ? BoxDecoration(
                            color: selectedBg,
                            shape: BoxShape.circle,
                          )
                        : null,
                    child: Text(
                      emoji,
                      style: const TextStyle(fontSize: 23),
                    ),
                  ),
                ),
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => Navigator.of(context).pop(
                  const _OverlayResult(openDrawer: true),
                ),
                child: SizedBox(
                  width: 38,
                  height: 38,
                  child: Icon(Icons.add, color: plusColor, size: 26),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.item,
    required this.bottomInset,
    required this.primaryColor,
    required this.mutedColor,
    required this.errorColor,
    required this.isDark,
  });

  final FlexiyoContextMenuItem item;
  final double bottomInset;
  final Color primaryColor;
  final Color mutedColor;
  final Color errorColor;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final textColor = item.disabled
        ? mutedColor
        : item.destructive
            ? errorColor
            : primaryColor;
    final pressedOverlay = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    final row = SizedBox(
      height: 48 + bottomInset,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, bottomInset),
        child: Row(
          children: [
            if (item.icon != null) ...[
              SizedBox(
                width: 24,
                child: Center(
                  child: HugeIcon(
                    icon: item.icon!,
                    size: 18,
                    color: textColor,
                  ),
                ),
              ),
              const SizedBox(width: 16),
            ],
            Expanded(
              child: Text(
                item.label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                style: TextStyle(
                  color: textColor,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (item.disabled) {
      return Opacity(opacity: 0.5, child: row);
    }

    return InkWell(
      onTap: () => Navigator.of(context).pop(_OverlayResult(menuId: item.id)),
      splashFactory: NoSplash.splashFactory,
      overlayColor: WidgetStatePropertyAll(
        item.destructive ? errorColor.withValues(alpha: 0.14) : pressedOverlay,
      ),
      child: row,
    );
  }
}
