import 'dart:async';

import 'package:flexiyo/core/app_version.dart';
import 'package:flexiyo/core/seen_status.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/screens/flicks/flicks_overlay_screen.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/media/network_media_cache.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/widgets/chat/app_popup_menu.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/flicks/flicks_orb_button.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class ChatsScreen extends ConsumerStatefulWidget {
  const ChatsScreen({super.key, this.selectedChatId});

  final String? selectedChatId;

  @override
  ConsumerState<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends ConsumerState<ChatsScreen>
    with WidgetsBindingObserver {
  String? _cryptoWarmupUserId;
  String _searchQuery = '';
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  List<UserProfile> _userResults = const [];
  bool _searchingUsers = false;
  Timer? _userSearchDebounce;
  int _userSearchSeq = 0;
  bool _hasUnviewedFlicks = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(chatsProvider.notifier).load();
      unawaited(_refreshUnviewedFlicks());
    });
  }

  Future<void> _refreshUnviewedFlicks() async {
    try {
      final flicks = await ref.read(apiServiceProvider).getFlicks();
      if (mounted && _hasUnviewedFlicks != flicks.isNotEmpty) {
        setState(() => _hasUnviewedFlicks = flicks.isNotEmpty);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _userSearchDebounce?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    // Inbox WebSocket already streams updates; avoid polling chats on every window focus.
    if (lifecycle == AppLifecycleState.resumed) {
      ref.read(chatsProvider.notifier).load();
    }
  }

  void _onSearchChanged(String value) {
    setState(() => _searchQuery = value);

    final query = value.trim();
    _userSearchDebounce?.cancel();
    if (query.isEmpty) {
      _userSearchSeq++;
      setState(() {
        _userResults = const [];
        _searchingUsers = false;
      });
      return;
    }

    setState(() => _searchingUsers = true);
    _userSearchDebounce = Timer(
      const Duration(milliseconds: 280),
      () => _searchUsers(query),
    );
  }

  Future<void> _searchUsers(String query) async {
    final seq = ++_userSearchSeq;
    try {
      final users = await ref.read(apiServiceProvider).searchUsers(query);
      if (!mounted || seq != _userSearchSeq) return;
      setState(() {
        _userResults = users;
        _searchingUsers = false;
      });
    } catch (_) {
      if (!mounted || seq != _userSearchSeq) return;
      setState(() {
        _userResults = const [];
        _searchingUsers = false;
      });
    }
  }

  Future<void> _openUser(UserProfile profile) async {
    if (!mounted) return;
    context.push('/${profile.username}');
  }

  Future<void> _startChatWithProfile(UserProfile profile) async {
    final existingConv = ref
        .read(chatsProvider)
        .chats
        .where((c) => c.otherProfileId == (profile.userId ?? profile.id))
        .firstOrNull;
    if (existingConv != null) {
      if (mounted) context.go('/chats/${existingConv.id}');
      return;
    }
    try {
      final api = ref.read(apiServiceProvider);
      final conv = await api.createChatWithProfile(profile.id);
      await ref.read(chatsProvider.notifier).upsertChat(conv);
      if (!mounted) return;
      context.go('/chats/${conv.id}');
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start chat: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final chatsState = ref.watch(chatsProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final userId = authState.user?.id;

    if (userId != null && userId != _cryptoWarmupUserId) {
      _cryptoWarmupUserId = userId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_warmUpCrypto(userId));
      });
    }

    final totalUnread = chatsState.chats.fold<int>(
      0,
      (sum, conv) => sum + conv.unreadCount,
    );
    final hasActivityBadge = totalUnread > 0 || chatsState.requestCount > 0;

    final isSearching = _searchQuery.trim().isNotEmpty;
    final chats = chatsState.chats.where((conv) {
      if (isSearching) {
        return conv.otherUsername
            .toLowerCase()
            .contains(_searchQuery.toLowerCase());
      }
      // Initiated chats without messages live in the top avatar rail only.
      return conv.lastMessageAt != null || conv.lastMessagePreview != null;
    }).toList();

    final userResults = isSearching
        ? _userResults.where((p) => p.userId != userId).toList()
        : const <UserProfile>[];

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        child: Stack(
          children: [
            RefreshIndicator(
              onRefresh: () {
                NetworkMediaCache.instance.triggerManualReload();
                return ref.read(chatsProvider.notifier).load(forceRefresh: true);
              },
              child: CustomScrollView(
                slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: SizedBox(
                    height: 44,
                    child: Row(
                      children: [
                        if (context.canPop()) ...[
                          IconButton(
                            onPressed: () => context.pop(),
                            icon: const HugeIcon(
                                icon: HugeIcons.strokeRoundedArrowLeft01),
                            visualDensity: VisualDensity.compact,
                          ),
                          const SizedBox(width: 4),
                        ],
                        ClipRRect(
                          borderRadius: BorderRadius.circular(9),
                          child: Image.asset(
                            'assets/images/app_icon.png',
                            width: 32,
                            height: 32,
                            fit: BoxFit.cover,
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(
                                'Flexiyo',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleLarge
                                    ?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 20,
                                      letterSpacing: -0.45,
                                    ),
                              ),
                              const SizedBox(width: 5),
                              Transform.translate(
                                offset: const Offset(0, 4),
                                child: Text(
                                  'v$appVersion',
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w500,
                                      ),
                                ),
                              ),
                              if (hasActivityBadge) ...[
                                const SizedBox(width: 7),
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFFF3040),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Builder(
                          builder: (avatarCtx) => IconButton(
                            onPressed: () async {
                              final action = await showFlexiyoContextMenu(
                                context: avatarCtx,
                                anchor:
                                    FlexiyoContextMenuAnchor.fromContext(avatarCtx),
                                align: FlexiyoContextMenuAlign.right,
                                items: const [
                                  FlexiyoContextMenuItem(
                                    id: 'profile',
                                    label: 'My profile',
                                    icon: HugeIcons.strokeRoundedUser,
                                  ),
                                  FlexiyoContextMenuItem(
                                    id: 'follow_requests',
                                    label: 'Follow requests',
                                    icon: HugeIcons.strokeRoundedUserLove01,
                                  ),
                                  FlexiyoContextMenuItem(
                                    id: 'settings',
                                    label: 'Settings',
                                    icon: HugeIcons.strokeRoundedSettings01,
                                  ),
                                ],
                              );
                              if (!context.mounted || action == null) return;
                              if (action == 'profile') {
                                context.push(
                                  '/${authState.activeProfile?.username ?? 'me'}',
                                );
                              } else if (action == 'follow_requests') {
                                context.push('/follow-requests');
                              } else if (action == 'settings') {
                                context.go('/settings');
                              }
                            },
                            tooltip: 'Account',
                            icon: UserAvatar(
                              username:
                                  authState.activeProfile?.username ?? 'U',
                              avatarUrl: authState.activeProfile?.avatarUrl,
                              radius: 15,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  child: CompactSearchBar(
                    controller: _searchController,
                    focusNode: _searchFocus,
                    hintText: 'Search',
                    showBackOnNonEmpty: true,
                    onChanged: _onSearchChanged,
                  ),
                ),
              ),
              if (_searchQuery.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 10),
                    child: _NotesRail(
                      myUsername: authState.activeProfile?.username ?? 'You',
                      chats: chatsState.chats,
                      onSelectChat: (conv) =>
                          context.go('/chats/${conv.id}'),
                    ),
                  ),
                ),
              if (_searchQuery.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Row(
                      children: [
                        Text(
                          'Messages',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: () => context.go('/chats/requests'),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Requests',
                                style: TextStyle(
                                  color: const Color(0xFF0095F6),
                                  fontWeight: chatsState.requestCount > 0
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              if (chatsState.requestCount > 0) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0095F6),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '${chatsState.requestCount}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (authState.user == null ||
                  (!chatsState.hasLoaded &&
                      chatsState.chats.isEmpty &&
                      chatsState.restrictedChats.isEmpty))
                // Skeleton mirrors the exact tile layout — no spinners.
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: ChatsSkeletonList(),
                )
              else if (chatsState.error != null &&
                  chatsState.chats.isEmpty)
                SliverFillRemaining(
                  child: _ErrorState(
                    message: chatsState.error!,
                    onRetry: () => ref
                        .read(chatsProvider.notifier)
                        .load(forceRefresh: true),
                  ),
                )
              else if (isSearching)
                ..._searchSlivers(
                  context,
                  chats,
                  userResults,
                  userId: userId,
                  isDark: isDark,
                )
              else if (chats.isEmpty)
                SliverFillRemaining(
                  child: _EmptyState(
                    onSearchTapped: () => _searchFocus.requestFocus(),
                  ),
                )
              else
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => _chatTile(
                        context,
                        chats[index],
                        userId: userId,
                        isDark: isDark,
                      ),
                      childCount: chats.length,
                    ),
                  ),
                const SliverToBoxAdapter(
                  child: SizedBox(height: 104),
                ),
              ],
            ),
          ),
          Positioned(
            bottom: 16,
            left: 0,
            right: 0,
            child: Center(
              child: FlicksOrbButton(
                hasUnviewedFlicks: _hasUnviewedFlicks,
                onTap: () async {
                  await FlicksOverlayScreen.show(context);
                  unawaited(_refreshUnviewedFlicks());
                },
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _chatTile(
    BuildContext context,
    Chat conv, {
    required String? userId,
    required bool isDark,
  }) {
    return _ChatTile(
      chat: conv,
      currentUserId: userId,
      isDark: isDark,
      isSelected: widget.selectedChatId == conv.id,
      onTap: () => context.go('/chats/${conv.id}'),
      onLongPress: () {
        AppPopupMenu.showInboxModal(
          context,
          chat: conv,
          onTogglePin: () =>
              ref.read(chatsProvider.notifier).togglePin(conv.id),
          onToggleMute: () =>
              ref.read(chatsProvider.notifier).toggleMute(conv.id),
          onToggleRestrict: () =>
              ref.read(chatsProvider.notifier).toggleRestrict(conv.id),
          onToggleBlock: () =>
              ref.read(chatsProvider.notifier).toggleBlock(conv.id),
          onDelete: () => _confirmDeleteChat(conv.id),
        );
      },
    );
  }

  Future<void> _confirmDeleteChat(String chatId) async {
    final confirmed = await ConfirmPopup.show(
      context,
      title: 'Delete chat?',
      message: 'Remove this chat and its messages from your inbox?',
      confirmLabel: 'Delete',
      cancelLabel: 'Cancel',
    );
    if (!confirmed || !mounted) return;
    await ref.read(chatsProvider.notifier).removeChat(chatId);
  }

  List<Widget> _searchSlivers(
    BuildContext context,
    List<Chat> friends,
    List<UserProfile> results, {
    required String? userId,
    required bool isDark,
  }) {
    final seenUserIds = <String>{
      for (final r in results)
        if (r.userId != null) r.userId!,
    };
    final people = <UserProfile>[
      ...results,
      for (final f in friends)
        if (!seenUserIds.contains(f.otherProfileId))
          UserProfile(
            id: f.otherProfileId,
            userId: f.otherProfileId,
            username: f.otherUsername,
          ),
    ];

    final slivers = <Widget>[];
    if (people.isNotEmpty) {
      slivers
        ..add(const SliverToBoxAdapter(
          child: _SearchSectionHeader('People'),
        ))
        ..add(
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) => _UserTile(
                user: people[index],
                onTap: () => _openUser(people[index]),
                onStartChat: () => _startChatWithProfile(people[index]),
              ),
              childCount: people.length,
            ),
          ),
        );
    }

    if (slivers.isEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 36, 16, 16),
            child: Center(
              child: Text(
                _searchingUsers
                    ? 'Searching…'
                    : 'No users found for "${_searchQuery.trim()}"',
                style: const TextStyle(color: Colors.grey),
              ),
            ),
          ),
        ),
      );
    }

    return slivers;
  }

  Future<void> _warmUpCrypto(String userId) async {
    try {
      await ref.read(chatCryptoProvider).ensureDeviceRegistered(userId: userId);
    } catch (_) {}
  }
}

/// Section label used while searching: "Friends" vs "Search Results".
class _SearchSectionHeader extends StatelessWidget {
  const _SearchSectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          color: isDark ? Colors.white60 : Colors.black54,
        ),
      ),
    );
  }
}

class _UserTile extends StatelessWidget {
  const _UserTile({
    required this.user,
    required this.onTap,
    required this.onStartChat,
  });

  final UserProfile user;
  final VoidCallback onTap;
  final VoidCallback onStartChat;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(
          children: [
            UserAvatar(username: user.username, radius: 24),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    user.name?.isNotEmpty == true ? user.name! : user.username,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : Colors.black,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '@${user.username}',
                    style: TextStyle(fontSize: 13, color: Colors.grey[500]),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onStartChat,
              tooltip: 'Message',
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedPencilEdit02,
                size: 24,
                color: Colors.grey[500],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NotesRail extends StatelessWidget {
  const _NotesRail({
    required this.myUsername,
    required this.chats,
    required this.onSelectChat,
  });

  final String myUsername;
  final List<Chat> chats;
  final ValueChanged<Chat> onSelectChat;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final labelColor = isDark ? Colors.white70 : Colors.black87;

    return SizedBox(
      height: 112,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        scrollDirection: Axis.horizontal,
        itemCount: 1 + chats.length,
        separatorBuilder: (_, __) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          if (index == 0) {
            return SizedBox(
              width: 78,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      UserAvatar(username: myUsername, radius: 34),
                      Positioned(
                        top: -2,
                        left: -2,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color:
                                isDark ? const Color(0xFF333333) : Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.15),
                                blurRadius: 4,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: HugeIcon(
                            icon: HugeIcons.strokeRoundedAdd01,
                            size: 16,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Your note',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            );
          }

          final conv = chats[index - 1];
          final hasUnread = conv.unreadCount > 0;

          return GestureDetector(
            onTap: () => onSelectChat(conv),
            child: SizedBox(
              width: 78,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UserAvatar(username: conv.otherUsername, radius: 34),
                  const SizedBox(height: 6),
                  Text(
                    conv.otherUsername,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: hasUnread ? FontWeight.w600 : FontWeight.w400,
                      color: labelColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ChatTile extends StatefulWidget {
  const _ChatTile({
    required this.chat,
    required this.currentUserId,
    required this.isDark,
    required this.onTap,
    this.isSelected = false,
    this.onLongPress,
  });

  final Chat chat;
  final String? currentUserId;
  final bool isDark;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_ChatTile> createState() => _ChatTileState();
}

class _ChatTileState extends State<_ChatTile> {
  static final Map<String, ({String? name, String? avatarUrl})> _profileCache =
      {};

  String? _displayName;
  String? _avatarUrl;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void didUpdateWidget(covariant _ChatTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat.otherProfileId != widget.chat.otherProfileId) {
      _loadProfile();
    }
  }

  Future<void> _loadProfile() async {
    final uid = widget.chat.otherProfileId;
    final cached = _profileCache[uid];
    if (cached != null) {
      _displayName = cached.name;
      _avatarUrl = cached.avatarUrl;
      return;
    }
    try {
      final row = await LocalDb.instance.getUserProfile(uid);
      if (row == null) return;
      final name = (row['name'] as String?)?.trim();
      final avatarUrl = row['avatar_url'] as String?;
      _profileCache[uid] = (
        name: (name != null && name.isNotEmpty) ? name : null,
        avatarUrl: avatarUrl,
      );
      if (mounted) {
        setState(() {
          _displayName = _profileCache[uid]!.name;
          _avatarUrl = _profileCache[uid]!.avatarUrl;
        });
      }
    } catch (_) {}
  }

  String _formatSubtitleTimestamp(DateTime? dt) {
    if (dt == null) return '';
    final now = DateTime.now();
    final diff = now.difference(dt.toLocal());

    if (diff.inMinutes < 1) return 'now';
    if (diff.inHours < 1) return '${diff.inMinutes}m';
    if (diff.inDays < 1) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${diff.inDays ~/ 7}w';
  }

  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    final isDark = widget.isDark;
    final hasUnread = chat.unreadCount > 0;
    final isRequestSent = chat.requestStatus == 'pending' &&
        chat.initiatedById == widget.currentUserId;
    final preview = Message.formatPreview(chat.lastMessagePreview);
    final timestamp = _formatSubtitleTimestamp(chat.lastMessageAt);

    final peerSeenAt = chat.peerSeenAt;
    final lastMessageAt = chat.lastMessageAt;
    final isSeen = !hasUnread &&
        !isRequestSent &&
        chat.lastMessageIsMine &&
        peerSeenAt != null &&
        (lastMessageAt == null || !peerSeenAt.isBefore(lastMessageAt));

    final String rawSubtitle;
    var appendTimestamp = true;
    if (isRequestSent) {
      rawSubtitle = 'Request sent';
      appendTimestamp = false;
    } else if (hasUnread) {
      if (chat.unreadCount >= 4) {
        rawSubtitle = '4+ new messages';
      } else if (chat.unreadCount > 1) {
        rawSubtitle = '${chat.unreadCount} new messages';
      } else {
        rawSubtitle = (preview != null &&
                preview != 'Encrypted message' &&
                preview.isNotEmpty)
            ? preview
            : '1 new message';
      }
    } else if (isSeen) {
      rawSubtitle = seenStatusLabel(peerSeenAt);
      appendTimestamp = false;
    } else if (chat.lastMessageIsMine) {
      rawSubtitle = sentStatusLabel(chat.lastMessageAt);
      appendTimestamp = false;
    } else if (preview != null && preview != 'Encrypted message') {
      rawSubtitle = preview;
    } else if (chat.lastMessageAt != null) {
      rawSubtitle = 'Sent a message';
    } else {
      rawSubtitle = 'New chat';
      appendTimestamp = false;
    }

    final nameColor = isDark ? Colors.white : Colors.black;
    final previewColor = hasUnread
        ? (isDark ? Colors.white : Colors.black87)
        : Colors.grey[500]!;
    final timingColor = Colors.grey[500]!;

    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: Container(
        color: widget.isSelected
            ? cs.primaryContainer.withValues(alpha: 0.35)
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            UserAvatar(
              username: chat.otherUsername,
              avatarUrl: _avatarUrl,
              radius: 25,
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _displayName ?? chat.otherUsername,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.2,
                      fontWeight: hasUnread ? FontWeight.w600 : FontWeight.w500,
                      color: nameColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 1),
                  RichText(
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    text: TextSpan(
                      style: DefaultTextStyle.of(context).style,
                      children: [
                        TextSpan(
                          text: rawSubtitle,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.2,
                            color: previewColor,
                            fontWeight:
                                hasUnread ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                        if (appendTimestamp && timestamp.isNotEmpty)
                          TextSpan(
                            text: ' · $timestamp',
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.2,
                              color: timingColor,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (chat.isMuted) ...[
              const SizedBox(width: 6),
              HugeIcon(
                icon: HugeIcons.strokeRoundedBellOff,
                size: 13,
                color: isDark ? Colors.white54 : Colors.black45,
              ),
            ],
            if (hasUnread) ...[
              const SizedBox(width: 8),
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: Color(0xFF1572DB),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onSearchTapped});
  final VoidCallback onSearchTapped;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedBubbleChat,
                size: 40,
                color: colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Your messages',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              'Search a username to start your first encrypted chat.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onSearchTapped,
              icon: const HugeIcon(icon: HugeIcons.strokeRoundedSearch01),
              label: const Text('Find people to message'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedWifiOff02,
              size: 40,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 12),
            const Text("Couldn't load messages"),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
