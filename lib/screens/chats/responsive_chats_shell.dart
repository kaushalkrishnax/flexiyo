import 'package:flexiyo/screens/chats/chats_screen.dart';
import 'package:flexiyo/screens/conversation/conversation_screen.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

class ResponsiveChatsShell extends StatelessWidget {
  const ResponsiveChatsShell({
    super.key,
    this.chatId,
    this.isMessageRequest = false,
    this.browseMode,
  });

  final String? chatId;
  final bool isMessageRequest;
  final String? browseMode;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final leftWidth = (constraints.maxWidth * 0.34).clamp(300.0, 380.0);
        final remainingWidth = constraints.maxWidth - leftWidth;
        final showSplitPane = remainingWidth >= 420.0;

        if (!showSplitPane) {
          if (chatId != null) {
            return ChatScreen(
              key: ValueKey(chatId),
              chatId: chatId!,
              isMessageRequest: isMessageRequest,
              browseMode: browseMode,
              embeddedInSplitPane: false,
            );
          }
          return const ChatsScreen();
        }

        final cs = Theme.of(context).colorScheme;
        return Scaffold(
          body: Row(
            children: [
              SizedBox(
                width: leftWidth,
                child: ChatsScreen(selectedChatId: chatId),
              ),
              VerticalDivider(
                width: 1,
                thickness: 1,
                color: cs.outlineVariant.withValues(alpha: 0.6),
              ),
              Expanded(
                child: chatId != null
                    ? ChatScreen(
                        key: ValueKey(chatId),
                        chatId: chatId!,
                        isMessageRequest: isMessageRequest,
                        browseMode: browseMode,
                        embeddedInSplitPane: true,
                      )
                    : _EmptyChatPane(colorScheme: cs),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EmptyChatPane extends StatelessWidget {
  const _EmptyChatPane({required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedMessage02,
                  size: 32,
                  color: colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Select a chat',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'Choose a chat from the sidebar or search for someone to message.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
