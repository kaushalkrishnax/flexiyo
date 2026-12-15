import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hugeicons/hugeicons.dart';

class ChatSelectionBar extends StatelessWidget {
  const ChatSelectionBar({
    super.key,
    required this.selectedCount,
    required this.onCancel,
    required this.onDeleteForMe,
  });

  final int selectedCount;
  final VoidCallback onCancel;
  final VoidCallback onDeleteForMe;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      color: colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            IconButton(
              icon: const HugeIcon(icon: HugeIcons.strokeRoundedCancel01),
              onPressed: onCancel,
              tooltip: 'Cancel',
            ),
            Expanded(
              child: Text(
                '$selectedCount selected',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            TextButton.icon(
              onPressed: selectedCount > 0 ? onDeleteForMe : null,
              icon: const HugeIcon(icon: HugeIcons.strokeRoundedDelete02),
              label: const Text('Delete for me'),
              style: TextButton.styleFrom(
                foregroundColor: colorScheme.error,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Empty state prompt: other user's avatar and name with a first message invite, shown at top center.
class ChatFirstMessageState extends StatelessWidget {
  const ChatFirstMessageState({super.key, required this.otherUsername});

  final String otherUsername;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        UserAvatar(username: otherUsername, radius: 40),
        const SizedBox(height: 14),
        Text(
          otherUsername,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
        ),
        const SizedBox(height: 6),
        Text(
          'Say hi — this is your first message.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
        ),
      ],
    );
  }
}

class ChatKeepAliveSlot extends StatefulWidget {
  const ChatKeepAliveSlot(
      {super.key, required this.keepAlive, required this.child});

  final bool keepAlive;
  final Widget child;

  @override
  State<ChatKeepAliveSlot> createState() => ChatKeepAliveSlotState();
}

class ChatKeepAliveSlotState extends State<ChatKeepAliveSlot>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.keepAlive;

  @override
  void didUpdateWidget(covariant ChatKeepAliveSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keepAlive != widget.keepAlive) {
      updateKeepAlive();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
