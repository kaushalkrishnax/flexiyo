import 'dart:async';

import 'package:flexiyo/core/app_version.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/providers/notes_provider.dart';
import 'package:flexiyo/core/image_picker/platform_image_picker.dart';
import 'package:flexiyo/screens/groups/group_info_screen.dart';
import 'package:flexiyo/screens/groups/new_message_sheet.dart';
import 'package:flexiyo/screens/media/camera_screen.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/services/profile_media_cache.dart';
import 'package:flexiyo/services/push_service.dart';
import 'package:flexiyo/widgets/chat/app_popup_menu.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/chats/inbox_tiles.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:flexiyo/widgets/notes/add_note_screen.dart';
import 'package:flexiyo/widgets/notes/notes_tray.dart';
import 'package:flexiyo/widgets/notes/owner_note_sheet.dart';
import 'package:flexiyo/widgets/notes/view_note_sheet.dart';
import 'package:flexiyo/widgets/web_android_download_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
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

  bool _searchingUsers = false;
  Timer? _userSearchDebounce;
  int _userSearchSeq = 0;
  final Map<String, List<UserProfile>> _userSearchCache = {};
  bool _webPushBannerDismissed = false;
  List<GroupSummary> _groups = const [];
  final List<GroupDetail> _newlyCreatedGroups = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(chatsProvider.notifier).load();
      unawaited(_loadGroups());
    });
  }

  Future<void> _loadGroups() async {
    try {
      final api = GroupApiService(ref.read(secureKeysProvider));
      final list = await api.listGroups();
      if (mounted) setState(() => _groups = list);
    } catch (_) {}
  }

  void _openGroup(GroupDetail group) {
    final groupApi = GroupApiService(ref.read(secureKeysProvider));
    final myProfileId = ref.read(authProvider).activeProfile?.id ?? '';
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GroupInfoScreen(
          group: group,
          myProfileId: myProfileId,
          groupApi: groupApi,
          onLeftGroup: () {
            Navigator.of(context).maybePop();
            setState(() {
              _newlyCreatedGroups.removeWhere((g) => g.id == group.id);
              _groups = _groups.where((g) => g.id != group.id).toList();
            });
          },
          onReportGroup: () {},
          onGroupCreated: (created) {
            setState(() => _newlyCreatedGroups.insert(0, created));
            _openGroup(created);
          },
        ),
      ),
    );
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
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {}

  void _onSearchChanged(String value) {
    setState(() => _searchQuery = value);

    final query = value.trim();
    _userSearchDebounce?.cancel();
    if (query.isEmpty) {
      _userSearchSeq++;
      setState(() {
        _searchingUsers = false;
      });
      return;
    }

    final cacheKey = query.toLowerCase();
    final cached = _userSearchCache[cacheKey];
    if (cached != null) {
      setState(() {
        _searchingUsers = false;
      });
      return;
    }

    setState(() => _searchingUsers = true);
    _userSearchDebounce = Timer(
      const Duration(milliseconds: 180),
      () => _searchUsers(query),
    );
  }

  Future<void> _searchUsers(String query) async {
    final seq = ++_userSearchSeq;
    try {
      final users = await ref.read(apiServiceProvider).searchUsers(query);
      if (!mounted || seq != _userSearchSeq) return;
      _userSearchCache[query.toLowerCase()] = users;
      setState(() {
        _searchingUsers = false;
      });
    } catch (_) {
      if (!mounted || seq != _userSearchSeq) return;
      setState(() {
        _searchingUsers = false;
      });
    }
  }

  Future<void> _startChatWithProfile(UserProfile profile) async {
    final existingConv = ref
        .read(chatsProvider)
        .chats
        .where((c) => c.otherProfileId == profile.id)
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

    final hasNotificationBadge = chatsState.hasNotifications;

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

    // Inbox search is restricted to initiated chats only (no global non-chatted users).
    const userResults = <UserProfile>[];

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        bottom: false,
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.metrics.pixels >=
                notification.metrics.maxScrollExtent - 180) {
              unawaited(ref.read(chatsProvider.notifier).loadMoreChats());
            }
            return false;
          },
          child: RefreshIndicator(
            onRefresh: () async {
              final urls = chats.map((c) => c.otherAvatarUrl).toList();
              unawaited(ProfileMediaCacheManager.evictUrls(urls));
              await ref.read(chatsProvider.notifier).load(forceRefresh: true);
            },
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding:
                        const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: SizedBox(
                      height: 46,
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.asset(
                              'assets/images/app_icon.png',
                              width: 34,
                              height: 34,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(width: 10),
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
                                        fontSize: 22,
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
                              ],
                            ),
                          ),
                          const WebAndroidDownloadButton(),
                          IconButton(
                            onPressed: () {
                              ref
                                  .read(chatsProvider.notifier)
                                  .clearNotificationsBadge();
                              context.push('/notifications');
                            },
                            tooltip: 'Notifications',
                            icon: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedHeart,
                                  size: 26,
                                  color: colorScheme.onSurface,
                                ),
                                if (hasNotificationBadge)
                                  Positioned(
                                    top: -1,
                                    right: -1,
                                    child: Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFF3040),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: colorScheme.surface,
                                          width: 2,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () {
                              final groupApi = GroupApiService(
                                ref.read(secureKeysProvider),
                              );
                              NewMessageSheet.show(
                                context,
                                groupApi: groupApi,
                                onSelectProfile: (p) async {
                                  await _startChatWithProfile(
                                    UserProfile(
                                      id: p.id,
                                      userId: '',
                                      username: p.username,
                                      name: p.name,
                                      avatarUrl: p.avatarUrl,
                                    ),
                                  );
                                },
                                onGroupCreated: (group) {
                                  setState(() {
                                    _newlyCreatedGroups.removeWhere(
                                      (g) => g.id == group.id,
                                    );
                                    _newlyCreatedGroups.insert(0, group);
                                  });
                                  _openGroup(group);
                                },
                              );
                            },
                            tooltip: 'New message',
                            icon: HugeIcon(
                              icon: HugeIcons.strokeRoundedPencilEdit02,
                              size: 24,
                              color: colorScheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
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
                      padding: const EdgeInsets.only(top: 10, bottom: 10),
                      child: NotesTray(
                        myProfileId: authState.activeProfile?.id ?? '',
                        myUsername: authState.activeProfile?.username ?? 'You',
                        myAvatarUrl: authState.activeProfile?.avatarUrl,
                        notes: ref.watch(notesProvider).notes,
                        onTapMyEmptyWithHint: (hint) =>
                            AddNoteScreen.show(context, initialPlaceholder: hint),
                        onTapMyNote: (note) => OwnerNoteSheet.show(context, note),
                        onTapFriendNote: (note) => ViewNoteSheet.show(context, note),
                        onLoadMore: () =>
                            ref.read(notesProvider.notifier).loadMore(),
                      ),
                    ),
                  ),
                if (_searchQuery.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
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
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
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
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '${chatsState.requestCount}',
                                      style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onPrimary,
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
                  if (isSearching)
                    Builder(
                      builder: (context) {
                        final q = _searchQuery.trim().toLowerCase();
                        final matchingGroups = _groups
                            .where((g) => g.name.toLowerCase().contains(q))
                            .toList();
                        if (matchingGroups.isEmpty) {
                          return const SliverToBoxAdapter(child: SizedBox.shrink());
                        }
                        return SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                                child: Text(
                                  'Group chats',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              for (final g in matchingGroups)
                                ListTile(
                                  leading: UserAvatar(
                                    username: g.name,
                                    avatarUrl: g.avatarUrl,
                                    radius: 23,
                                  ),
                                  title: Text(
                                    g.name,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${g.memberCount} members',
                                    style: TextStyle(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  onTap: () async {
                                    try {
                                      final api = GroupApiService(
                                        ref.read(secureKeysProvider),
                                      );
                                      final detail = await api.getGroup(g.id);
                                      if (mounted) _openGroup(detail);
                                    } catch (_) {}
                                  },
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  if (!isSearching && _newlyCreatedGroups.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Column(
                        children: [
                          for (final g in _newlyCreatedGroups)
                            ListTile(
                              leading: UserAvatar(
                                username: g.name,
                                avatarUrl: g.avatarUrl,
                                radius: 24,
                              ),
                              title: Text(
                                g.name,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                              subtitle: Text(
                                '${g.memberCount} members',
                                style: TextStyle(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              trailing: IconButton(
                                tooltip: 'Dismiss',
                                onPressed: () => setState(() {
                                  _newlyCreatedGroups
                                      .removeWhere((item) => item.id == g.id);
                                }),
                                icon: HugeIcon(
                                  icon: HugeIcons.strokeRoundedCancel01,
                                  size: 18,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              onTap: () => _openGroup(g),
                            ),
                        ],
                      ),
                    ),
                  if (PushService.shouldPromptWebPermission &&
                      !_webPushBannerDismissed)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Material(
                          color: colorScheme.primaryContainer
                              .withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.notifications_active_outlined,
                                  size: 18,
                                  color: colorScheme.onPrimaryContainer,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Enable browser notifications for new messages',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      color: colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () async {
                                    final api = ref.read(apiServiceProvider);
                                    await PushService
                                        .requestWebPermissionAndSubscribe(
                                      register: (token, platform) =>
                                          api.registerPushToken(
                                        token,
                                        platform: platform,
                                      ),
                                      getVapidPublicKey: api.getVapidPublicKey,
                                    );
                                    if (mounted) {
                                      setState(
                                        () => _webPushBannerDismissed = true,
                                      );
                                    }
                                  },
                                  child: const Text('Enable'),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.close, size: 16),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => setState(
                                    () => _webPushBannerDismissed = true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                if (authState.user == null ||
                    (!chatsState.hasLoaded &&
                        chatsState.chats.isEmpty &&
                        chatsState.restrictedChats.isEmpty))
                  // Skeleton mirrors the exact tile layout , no spinners.
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: ChatsSkeletonList(),
                  )
                else if (chatsState.error != null && chatsState.chats.isEmpty)
                  SliverFillRemaining(
                    child: InboxErrorState(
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
                    child: InboxEmptyState(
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
                if (chatsState.isLoadingMore)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(child: FlexiyoSpinner(size: 24)),
                    ),
                  ),
                const SliverToBoxAdapter(
                  child: SizedBox(height: 96),
                ),
              ],
            ),
          ),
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
    return InboxChatTile(
      chat: conv,
      currentUserId: userId,
      isDark: isDark,
      isSelected: widget.selectedChatId == conv.id,
      onTap: () => context.go('/chats/${conv.id}'),
      onCameraTap: () => _openChatCamera(conv),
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

  Future<void> _openChatCamera(Chat conv) async {
    if (kIsWeb) {
      final bytes = await pickImageBytes(fromCamera: true);
      if (bytes == null || !mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CameraScreen(
            chatId: conv.id,
            initialImage: bytes,
            otherUsername: conv.otherUsername,
          ),
        ),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CameraScreen(
          chatId: conv.id,
          otherUsername: conv.otherUsername,
        ),
      ),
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
    final seenIds = <String>{};
    final seenUsernames = <String>{};
    final people = <UserProfile>[];

    void addUnique(UserProfile profile) {
      final uname = profile.username.toLowerCase();
      if (seenIds.contains(profile.id) || seenUsernames.contains(uname)) {
        return;
      }
      seenIds.add(profile.id);
      seenUsernames.add(uname);
      people.add(profile);
    }

    for (final r in results) {
      addUnique(r);
    }
    for (final f in friends) {
      addUnique(UserProfile(
        id: f.otherProfileId,
        userId: f.otherProfileId,
        username: f.otherUsername,
        name: f.otherName,
        avatarUrl: f.otherAvatarUrl,
      ));
    }

    final slivers = <Widget>[];
    if (people.isNotEmpty) {
      slivers
        ..add(const SliverToBoxAdapter(
          child: InboxSearchSectionHeader('People'),
        ))
        ..add(
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) => InboxUserTile(
                user: people[index],
                onTap: () => _startChatWithProfile(people[index]),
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

// Section label used while searching: "Friends" vs "Search Results".
