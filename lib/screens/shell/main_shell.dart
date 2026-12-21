import 'package:flexiyo/core/back_handler.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/providers/flicks_badge_provider.dart';
import 'package:flexiyo/screens/chats/responsive_chats_shell.dart';
import 'package:flexiyo/screens/flicks/flicks_overlay_screen.dart';
import 'package:flexiyo/screens/profile/profile_screen.dart';
import 'package:flexiyo/screens/search/search_screen.dart';
import 'package:flexiyo/widgets/navigation/flexiyo_bottom_nav_bar.dart';
import 'package:flexiyo/widgets/navigation/flexiyo_side_nav_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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
  final List<int> _tabHistory = [];

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialTab.clamp(0, 2);
    BackDismissRegistry.instance.addListener(_onBackRegistryChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(flicksBadgeProvider.notifier).refresh();
      }
    });
  }

  @override
  void dispose() {
    BackDismissRegistry.instance.removeListener(_onBackRegistryChanged);
    super.dispose();
  }

  void _onBackRegistryChanged() {
    if (mounted) setState(() {});
  }

  void _selectTab(int index) {
    if (index == _currentIndex) return;
    setState(() {
      _tabHistory.remove(index);
      _tabHistory.remove(_currentIndex);
      _tabHistory.add(_currentIndex);
      _currentIndex = index;
    });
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

  @override
  Widget build(BuildContext context) {
    final activeProfile = ref.watch(authProvider).activeProfile;
    final chats = ref.watch(chatsProvider).chats;
    final flicksBadge = ref.watch(flicksBadgeProvider);
    final unreadCount =
        chats.fold<int>(0, (sum, c) => sum + (c.unreadCount > 0 ? 1 : 0));

    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final isWideScreen = MediaQuery.sizeOf(context).width >= 740;
    final showBottomBar = !isWideScreen && !keyboardOpen && widget.chatId == null;
    final canPopApp = !BackDismissRegistry.instance.hasActive &&
        widget.chatId == null &&
        _tabHistory.isEmpty &&
        _currentIndex == 0;

    return PopScope(
      canPop: canPopApp,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (BackDismissRegistry.instance.tryDismissTop()) {
          return;
        }
        if (widget.chatId != null) {
          if (mounted) {
            setState(() => _tabHistory.clear());
          }
          context.go('/chats');
          return;
        }
        if (_tabHistory.isNotEmpty) {
          setState(() {
            _currentIndex = _tabHistory.removeLast();
          });
          return;
        }
        if (_currentIndex != 0) {
          setState(() => _currentIndex = 0);
        }
      },
      child: Scaffold(
        extendBody: !isWideScreen,
        body: Row(
          children: [
            if (isWideScreen)
              FlexiyoSideNavBar(
                currentIndex: _currentIndex,
                onSelectTab: _selectTab,
                onOpenFlicks: () async {
                  await FlicksOverlayScreen.show(context);
                  if (mounted) {
                    ref.read(flicksBadgeProvider.notifier).refresh();
                  }
                },
                avatarUrl: activeProfile?.avatarUrl,
                username: activeProfile?.username ?? 'User',
                unreadChatsCount: unreadCount,
                flicksUnviewedCount: flicksBadge.unviewedCount,
                flicksPreviewBytes: flicksBadge.latestPreviewBytes,
                flicksHasUnseenReactions: flicksBadge.hasUnseenReactions,
              ),
            Expanded(
              child: IndexedStack(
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
            ),
          ],
        ),
        bottomNavigationBar: showBottomBar
            ? FlexiyoBottomNavBar(
                currentIndex: _currentIndex,
                onSelectTab: _selectTab,
                onOpenFlicks: () async {
                  await FlicksOverlayScreen.show(context);
                  if (mounted) {
                    ref.read(flicksBadgeProvider.notifier).refresh();
                  }
                },
                avatarUrl: activeProfile?.avatarUrl,
                username: activeProfile?.username ?? 'User',
                unreadChatsCount: unreadCount,
                flicksUnviewedCount: flicksBadge.unviewedCount,
                flicksPreviewBytes: flicksBadge.latestPreviewBytes,
                flicksHasUnseenReactions: flicksBadge.hasUnseenReactions,
              )
            : null,
      ),
    );
  }
}
