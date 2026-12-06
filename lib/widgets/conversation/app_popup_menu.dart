import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/models/conversation.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

class AppPopupMenu {
  AppPopupMenu._();

  static const _emojis = ['❤️', '😂', '😮', '😢', '😡', '👍'];

  static Future<void> showMessageMenu(
    BuildContext context, {
    required bool isMine,
    required Message message,
    required Offset tapPosition,
    required VoidCallback onReply,
    VoidCallback? onEdit,
    VoidCallback? onCopy,
    VoidCallback? onUnsend,
    required VoidCallback onDeleteForMe,
    ValueChanged<String>? onReact,
  }) async {
    final items = <FlexiyoContextMenuItem>[
      const FlexiyoContextMenuItem(
        id: 'reply',
        label: 'Reply',
        icon: HugeIcons.strokeRoundedArrowTurnBackward,
      ),
      if (onEdit != null)
        const FlexiyoContextMenuItem(
          id: 'edit',
          label: 'Edit',
          icon: HugeIcons.strokeRoundedPencilEdit01,
        ),
      if (onCopy != null)
        const FlexiyoContextMenuItem(
          id: 'copy',
          label: 'Copy',
          icon: HugeIcons.strokeRoundedCopy01,
        ),
      if (onUnsend != null)
        const FlexiyoContextMenuItem(
          id: 'unsend',
          label: 'Unsend',
          icon: HugeIcons.strokeRoundedDelete02,
          destructive: true,
        ),
      const FlexiyoContextMenuItem(
        id: 'delete',
        label: 'Delete for me',
        icon: HugeIcons.strokeRoundedDelete01,
        destructive: true,
      ),
    ];

    final header = onReact != null && !message.isUnsent
        ? Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: _emojis.map((emoji) {
              return InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () {
                  Navigator.of(context).pop();
                  onReact(emoji);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Text(
                    emoji,
                    style: const TextStyle(
                      fontSize: 22,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              );
            }).toList(),
          )
        : null;

    final selected = await showFlexiyoContextMenu(
      context: context,
      anchor: FlexiyoContextMenuAnchor.fromOffset(tapPosition),
      align: isMine
          ? FlexiyoContextMenuAlign.right
          : FlexiyoContextMenuAlign.left,
      header: header,
      items: items,
    );

    switch (selected) {
      case 'reply':
        onReply();
      case 'edit':
        onEdit?.call();
      case 'copy':
        onCopy?.call();
      case 'unsend':
        onUnsend?.call();
      case 'delete':
        onDeleteForMe();
    }
  }

  static Future<void> showInboxModal(
    BuildContext context, {
    required Conversation conversation,
    FlexiyoContextMenuAnchor? anchor,
    required VoidCallback onTogglePin,
    required VoidCallback onToggleMute,
    required VoidCallback onToggleRestrict,
    required VoidCallback onToggleBlock,
    required VoidCallback onSetDisappearingTimer,
    required VoidCallback onDelete,
  }) async {
    final items = <FlexiyoContextMenuItem>[
      FlexiyoContextMenuItem(
        id: 'pin',
        label: conversation.isPinned ? 'Unpin' : 'Pin',
        icon: HugeIcons.strokeRoundedPin,
      ),
      FlexiyoContextMenuItem(
        id: 'mute',
        label: conversation.isMuted ? 'Unmute' : 'Mute',
        icon: conversation.isMuted
            ? HugeIcons.strokeRoundedNotification01
            : HugeIcons.strokeRoundedNotificationOff01,
      ),
      const FlexiyoContextMenuItem(
        id: 'timer',
        label: 'Disappearing messages',
        icon: HugeIcons.strokeRoundedClock01,
      ),
      FlexiyoContextMenuItem(
        id: 'restrict',
        label: conversation.isRestricted ? 'Unrestrict' : 'Restrict',
        icon: HugeIcons.strokeRoundedUserBlock01,
      ),
      const FlexiyoContextMenuItem(
        id: 'block',
        label: 'Block',
        icon: HugeIcons.strokeRoundedCircleSlash2,
        destructive: true,
      ),
      const FlexiyoContextMenuItem(
        id: 'delete',
        label: 'Delete',
        icon: HugeIcons.strokeRoundedDelete01,
        destructive: true,
      ),
    ];

    final resolvedAnchor = anchor ??
        FlexiyoContextMenuAnchor.fromOffset(
          Offset(
            MediaQuery.sizeOf(context).width * 0.5,
            MediaQuery.sizeOf(context).height * 0.35,
          ),
        );

    final selected = await showFlexiyoContextMenu(
      context: context,
      anchor: resolvedAnchor,
      items: items,
    );

    switch (selected) {
      case 'pin':
        onTogglePin();
      case 'mute':
        onToggleMute();
      case 'timer':
        onSetDisappearingTimer();
      case 'restrict':
        onToggleRestrict();
      case 'block':
        onToggleBlock();
      case 'delete':
        onDelete();
    }
  }

  static Future<int?> showDisappearingTimerPicker(
    BuildContext context, {
    required int currentSeconds,
  }) {
    return showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Disappearing messages'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Messages disappear for both people after they are read.',
              style: Theme.of(dialogContext).textTheme.bodyMedium,
            ),
            const SizedBox(height: 10),
            RadioGroup<int>(
              groupValue: currentSeconds,
              onChanged: (value) => Navigator.of(dialogContext).pop(value),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: AppConstants.disappearingTimerOptions
                    .map(
                      (seconds) => RadioListTile<int>(
                        value: seconds,
                        title: Text(_timerLabel(seconds)),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    )
                    .toList(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  static String _timerLabel(int seconds) {
    return switch (seconds) {
      0 => 'None',
      3600 => 'After 1 hour',
      21600 => 'After 6 hours',
      86400 => 'After 24 hours',
      604800 => 'After 7 days',
      _ => 'After reading',
    };
  }
}

Future<void> showRequestsListsMenu(
  BuildContext context, {
  required VoidCallback onRestricted,
  required VoidCallback onBlocked,
  Rect? position,
}) async {
  final anchor = position != null
      ? FlexiyoContextMenuAnchor(
          position: position.topLeft,
          size: position.size,
        )
      : FlexiyoContextMenuAnchor.fromOffset(
          Offset(MediaQuery.sizeOf(context).width - 24, 64),
        );

  final selected = await showFlexiyoContextMenu(
    context: context,
    anchor: anchor,
    align: FlexiyoContextMenuAlign.right,
    items: const [
      FlexiyoContextMenuItem(
        id: 'restricted',
        label: 'Restricted',
        icon: HugeIcons.strokeRoundedUserBlock01,
      ),
      FlexiyoContextMenuItem(
        id: 'blocked',
        label: 'Blocked',
        icon: HugeIcons.strokeRoundedCircleSlash2,
        destructive: true,
      ),
    ],
  );

  if (selected == 'restricted') {
    onRestricted();
  } else if (selected == 'blocked') {
    onBlocked();
  }
}
