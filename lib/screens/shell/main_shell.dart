import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/screens/chats/responsive_chats_shell.dart';
import 'package:flexiyo/screens/profile/profile_screen.dart';
import 'package:flexiyo/screens/search/search_screen.dart';
import 'package:flexiyo/widgets/navigation/flexiyo_bottom_nav_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';

class MainShell extends ConsumerStatefulWidget {
  const MainShell({
    super.key,
    this.initialTab = 0,
    this.chatId,
    this.isMessageRequest = false,
    this.browseMode,
  });

  final int initialTab;
  final String? chatId;
  final bool isMessageRequest;
  final String? browseMode;

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialTab.clamp(0, 2);
  }

  @override
  void didUpdateWidget(covariant MainShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.chatId != null && widget.chatId != oldWidget.chatId) {
      _currentIndex = 0;
    } else if (widget.initialTab != oldWidget.initialTab &&
        widget.chatId == null) {
      _currentIndex = widget.initialTab.clamp(0, 2);
    }
  }

  void _openFlicksModal() {
    final cs = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: cs.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 20),
              HugeIcon(
                icon: HugeIcons.strokeRoundedSparkles,
                size: 36,
                color: cs.primary,
              ),
              const SizedBox(height: 12),
              Text(
                'Flicks',
                style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                'Short encrypted moments are coming in v1.0.6.',
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeProfile = ref.watch(authProvider).activeProfile;
    final chats = ref.watch(chatsProvider).chats;
    final unreadCount = chats.fold<int>(0, (sum, c) => sum + (c.unreadCount > 0 ? 1 : 0));

    final showBottomBar = widget.chatId == null || MediaQuery.sizeOf(context).width >= 740;

    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          ResponsiveChatsShell(
            chatId: widget.chatId,
            isMessageRequest: widget.isMessageRequest,
            browseMode: widget.browseMode,
          ),
          const SearchScreen(),
          const ProfileScreen(),
        ],
      ),
      bottomNavigationBar: showBottomBar
          ? FlexiyoBottomNavBar(
              currentIndex: _currentIndex,
              onSelectTab: (index) => setState(() => _currentIndex = index),
              onOpenFlicks: _openFlicksModal,
              avatarUrl: activeProfile?.avatarUrl,
              username: activeProfile?.username ?? 'User',
              unreadChatsCount: unreadCount,
            )
          : null,
    );
  }
}
