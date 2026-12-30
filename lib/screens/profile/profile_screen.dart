import 'dart:ui';

import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/screens/profile/edit_profile_screen.dart';
import 'package:flexiyo/screens/profile/suggested_for_you_screen.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/profile_media_cache.dart';
import 'package:flexiyo/services/suggested_profiles_cache.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/core/web_url/web_url_sync.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/safety/report_sheet.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/external_link_dialog.dart';
import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:flexiyo/widgets/profile/follow_list_sheet.dart';
import 'package:flexiyo/widgets/profile/profile_avatar_overlay.dart';
import 'package:flexiyo/widgets/profile/profile_switcher_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:share_plus/share_plus.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key, this.profileId, this.isVisible = true});

  final String? profileId;
  final bool isVisible;

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen>
    with WidgetsBindingObserver {
  Future<void>? _loadInFlight;
  DateTime? _lastLoadedAt;
  String? _lastLoadedProfileId;
  UserProfile? _profile;
  bool _loading = true;
  bool _followBusy = false;
  bool _messageBusy = false;
  bool _canViewFollowLists = true;
  bool? _localBlockedOverride;
  bool? _localRestrictedOverride;
  List<UserProfile> _initialFollowers = const [];
  List<UserProfile> _initialFollowing = const [];
  List<SuggestedProfile> _suggestedProfiles = const [];
  final Set<String> _followedSuggestionIds = <String>{};
  final Set<String> _requestedSuggestionIds = <String>{};
  final Set<String> _busySuggestionIds = <String>{};
  String? _error;

  final GlobalKey _menuButtonKey = GlobalKey();

  String? get _resolvedProfileId =>
      widget.profileId ?? ref.read(authProvider).activeProfile?.id;

  bool get _isOwnProfile {
    final auth = ref.read(authProvider);
    final id = _resolvedProfileId;
    if (id == null) return true;
    return auth.ownProfiles.any(
      (p) => p.id == id || p.username.toLowerCase() == id.toLowerCase(),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.isVisible) {
      _loadProfile();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool _isStale(String? targetId) {
    final last = _lastLoadedAt;
    if (last == null || _lastLoadedProfileId != targetId) return true;
    return DateTime.now().difference(last) > const Duration(seconds: 60);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {}

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profileId != widget.profileId) {
      _loadProfile(force: true);
    } else if (!oldWidget.isVisible &&
        widget.isVisible &&
        _isStale(_resolvedProfileId)) {
      _loadProfile();
    }
  }

  Future<void> _loadProfile({bool force = false}) {
    final existing = _loadInFlight;
    if (existing != null) return existing;
    if (!force && !_isStale(_resolvedProfileId) && _profile != null) {
      return Future.value();
    }
    final future = _runLoadProfile().whenComplete(() {
      _loadInFlight = null;
    });
    _loadInFlight = future;
    return future;
  }

  Future<void> _runLoadProfile() async {
    final id = _resolvedProfileId;
    if (id == null) {
      try {
        await ref
            .read(authProvider.notifier)
            .refreshOwnProfiles(rethrowErrors: true);
      } catch (e) {
        if (mounted) {
          setState(() {
            _error = e.toString();
            _loading = false;
          });
        }
        return;
      }
      final fallbackId = ref.read(authProvider).activeProfile?.id;
      if (fallbackId == null) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      await _fetchById(fallbackId);
      return;
    }
    await _fetchById(id);
  }

  Future<void> _fetchById(String id) async {
    final cachedRow = await LocalDb.instance.getUserProfile(id);
    if (cachedRow != null && mounted && _profile == null) {
      setState(() {
        _profile = UserProfile.fromJson(cachedRow);
        _loading = false;
      });
    }

    try {
      final payload = await ref.read(apiServiceProvider).getProfilePage(id);
      final fetched = payload.profile;
      final auth = ref.read(authProvider);
      final ownIds = auth.ownProfiles.map((p) => p.id);
      final isOwn = ownIds.contains(fetched.id);
      final withOwnership =
          isOwn ? fetched.copyWith(userId: auth.user?.id) : fetched;
      await LocalDb.instance.upsertUserProfile(withOwnership.toDbRow());
      if (isOwn) {
        ref.read(authProvider.notifier).updateCachedProfile(withOwnership);
      }

      final ownerId = auth.activeProfile?.id ?? '';
      List<SuggestedProfile> picked = const [];
      if (auth.isAuthenticated && ownerId.isNotEmpty) {
        if (payload.suggestedProfiles.isNotEmpty) {
          await SuggestedProfilesCache.instance.mergeFromServer(
            ownerId,
            payload.suggestedProfiles,
          );
        }
        if (payload.canViewFollowLists) {
          picked = await SuggestedProfilesCache.instance.pickUpToFive(
            ownerId,
            payload.suggestedProfiles,
            excludeProfileId: fetched.id,
          );
        }
      }

      if (!mounted) return;
      _lastLoadedAt = DateTime.now();
      _lastLoadedProfileId = _resolvedProfileId ?? withOwnership.id;
      setState(() {
        _profile = withOwnership;
        _canViewFollowLists = payload.canViewFollowLists;
        _initialFollowers = payload.initialFollowers;
        _initialFollowing = payload.initialFollowing;
        _suggestedProfiles = picked;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _profile == null ? e.toString() : null;
        _loading = false;
      });
    }
  }

  void _showAuthRequiredDialog() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Log in to Flexiyo'),
        content: const Text(
          'Log in or sign up to follow profiles, send messages, and see more.',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              context.go('/register');
            },
            child: const Text('Sign up'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              context.go('/login');
            },
            child: const Text('Log in'),
          ),
        ],
      ),
    );
  }

  void _openFollowSheet(UserProfile profile, FollowListKind kind) {
    if (!ref.read(authProvider).isAuthenticated) {
      _showAuthRequiredDialog();
      return;
    }
    if (!_canViewFollowLists && !_isOwnProfile) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This account is private. Follow to see their followers and following.',
          ),
        ),
      );
      return;
    }
    FollowListSheet.show(
      context,
      profileId: profile.id,
      kind: kind,
      initialProfiles: kind == FollowListKind.followers
          ? _initialFollowers
          : _initialFollowing,
    );
  }

  void _openSuggestedForYou() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const SuggestedForYouScreen(),
      ),
    );
  }

  Future<void> _toggleSuggestionFollow(SuggestedProfile s) async {
    if (!ref.read(authProvider).isAuthenticated) {
      _showAuthRequiredDialog();
      return;
    }
    if (_busySuggestionIds.contains(s.id)) return;
    final ownerId = ref.read(authProvider).activeProfile?.id ?? '';
    final isFollowing = _followedSuggestionIds.contains(s.id);
    final isRequested = _requestedSuggestionIds.contains(s.id);
    setState(() => _busySuggestionIds.add(s.id));
    try {
      final api = ref.read(apiServiceProvider);
      if (isFollowing || isRequested) {
        await api.unfollowProfile(s.id);
        if (!mounted) return;
        setState(() {
          _followedSuggestionIds.remove(s.id);
          _requestedSuggestionIds.remove(s.id);
        });
      } else {
        final res = await api.followProfile(s.id);
        if (ownerId.isNotEmpty) {
          await SuggestedProfilesCache.instance.removeFollowed(ownerId, s.id);
        }
        if (!mounted) return;
        setState(() {
          if (res['is_requested'] == true) {
            _requestedSuggestionIds.add(s.id);
          } else {
            _followedSuggestionIds.add(s.id);
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update follow: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _busySuggestionIds.remove(s.id));
      }
    }
  }

  Future<void> _toggleFollow() async {
    if (!ref.read(authProvider).isAuthenticated) {
      _showAuthRequiredDialog();
      return;
    }
    final p = _profile;
    if (p == null || _followBusy) return;
    _followBusy = true;
    final wasActive = p.isFollowing || p.isRequested;
    final nextFollowing = !wasActive && !p.isPrivate;
    final nextRequested = !wasActive && p.isPrivate;
    final delta = p.isFollowing ? -1 : (nextFollowing ? 1 : 0);

    setState(() {
      _profile = p.copyWith(
        isFollowing: nextFollowing,
        isRequested: nextRequested,
        followersCount: (p.followersCount + delta).clamp(0, 1 << 30),
      );
    });

    try {
      final api = ref.read(apiServiceProvider);
      final res = !wasActive
          ? await api.followProfile(p.id)
          : await api.unfollowProfile(p.id);
      if (!wasActive) {
        final ownerId = ref.read(authProvider).activeProfile?.id ?? '';
        if (ownerId.isNotEmpty) {
          await SuggestedProfilesCache.instance.removeFollowed(ownerId, p.id);
        }
      }
      if (!mounted) return;
      setState(() {
        _profile = _profile?.copyWith(
          isFollowing: res['is_following'] == true,
          isRequested: res['is_requested'] == true,
          followersCount:
              (res['followers_count'] as num?)?.toInt() ?? p.followersCount,
          matesCount: (res['mates_count'] as num?)?.toInt() ?? p.matesCount,
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _profile = p);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update follow: $e')),
      );
    } finally {
      _followBusy = false;
    }
  }

  Future<void> _openMessage() async {
    if (!ref.read(authProvider).isAuthenticated) {
      _showAuthRequiredDialog();
      return;
    }
    final p = _profile;
    if (p == null || _messageBusy) return;
    setState(() => _messageBusy = true);
    try {
      final api = ref.read(apiServiceProvider);
      final conv = await api.createChatWithProfile(p.id);
      await ref.read(chatsProvider.notifier).upsertChat(conv);
      if (!mounted) return;
      context.go('/chats/${conv.id}');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open chat: $e')),
      );
    } finally {
      if (mounted) setState(() => _messageBusy = false);
    }
  }

  Future<void> _openEdit({bool autoPickAvatar = false}) async {
    final p = _profile;
    if (p == null) return;
    final updated = await Navigator.of(context).push<UserProfile>(
      MaterialPageRoute(
        builder: (_) => EditProfileScreen(
          profile: p,
          autoPickAvatar: autoPickAvatar,
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _profile = updated);
    }
  }

  bool _isProfileBlocked(UserProfile profile) {
    if (_localBlockedOverride != null) return _localBlockedOverride!;
    return ref
        .read(chatsProvider)
        .blockedChats
        .any((c) => c.otherProfileId == profile.id);
  }

  bool _isProfileRestricted(UserProfile profile) {
    if (_localRestrictedOverride != null) return _localRestrictedOverride!;
    return ref
        .read(chatsProvider)
        .restrictedChats
        .any((c) => c.otherProfileId == profile.id);
  }

  Future<void> _toggleRestrictProfile(UserProfile profile) async {
    final wasRestricted = _isProfileRestricted(profile);
    setState(() => _localRestrictedOverride = !wasRestricted);
    try {
      final chatsState = ref.read(chatsProvider);
      final existing = [
        ...chatsState.chats,
        ...chatsState.restrictedChats,
        ...chatsState.blockedChats,
      ].where((c) => c.otherProfileId == profile.id).firstOrNull;
      final conv = existing ??
          await ref.read(apiServiceProvider).createChatWithProfile(profile.id);
      if (existing == null) {
        await ref.read(chatsProvider.notifier).upsertChat(conv);
      }
      await ref
          .read(chatsProvider.notifier)
          .setRestricted(conv.id, !wasRestricted, fallback: conv);
      if (!mounted) return;
      setState(() => _localRestrictedOverride = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            wasRestricted
                ? 'Unrestricted @${profile.username}'
                : 'Restricted @${profile.username}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _localRestrictedOverride = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update restriction: $e')),
      );
    }
  }

  Future<void> _toggleBlockProfile(UserProfile profile) async {
    final wasBlocked = _isProfileBlocked(profile);
    setState(() => _localBlockedOverride = !wasBlocked);
    try {
      final chatsState = ref.read(chatsProvider);
      final existing = [
        ...chatsState.chats,
        ...chatsState.blockedChats,
        ...chatsState.restrictedChats,
      ].where((c) => c.otherProfileId == profile.id).firstOrNull;
      final conv = existing ??
          await ref.read(apiServiceProvider).createChatWithProfile(profile.id);
      if (existing == null) {
        await ref.read(chatsProvider.notifier).upsertChat(conv);
      }
      await ref
          .read(chatsProvider.notifier)
          .setBlocked(conv.id, !wasBlocked, fallback: conv);
      if (!mounted) return;
      setState(() => _localBlockedOverride = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            wasBlocked
                ? 'Unblocked @${profile.username}'
                : 'Blocked @${profile.username}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _localBlockedOverride = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update block status: $e')),
      );
    }
  }

  void _copyProfileUrl(UserProfile profile) {
    final url = '${AppConstants.appBaseUrl}/${profile.username}';
    Clipboard.setData(ClipboardData(text: url));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Profile URL copied')),
    );
  }

  void _shareProfile(UserProfile profile) {
    final url = '${AppConstants.appBaseUrl}/${profile.username}';
    SharePlus.instance.share(ShareParams(text: url));
  }

  Future<void> _openProfileMenu(UserProfile profile) async {
    final anchorContext = _menuButtonKey.currentContext ?? context;
    final anchor = FlexiyoContextMenuAnchor.fromContext(anchorContext);
    final isOwn = _isOwnProfile;

    final items = <FlexiyoContextMenuItem>[
      const FlexiyoContextMenuItem(
        id: 'about',
        label: 'About this profile',
        icon: HugeIcons.strokeRoundedUserCircle,
      ),
      if (!isOwn && profile.isFollowedBy)
        const FlexiyoContextMenuItem(
          id: 'remove_follower',
          label: 'Remove follower',
          icon: HugeIcons.strokeRoundedUserMinus01,
          destructive: true,
        ),
      const FlexiyoContextMenuItem(
        id: 'copy_url',
        label: 'Copy profile URL',
        icon: HugeIcons.strokeRoundedLink01,
      ),
      const FlexiyoContextMenuItem(
        id: 'share',
        label: 'Share this profile',
        icon: HugeIcons.strokeRoundedShare08,
      ),
      if (!isOwn) ...[
        FlexiyoContextMenuItem(
          id: 'restrict',
          label: _isProfileRestricted(profile) ? 'Unrestrict' : 'Restrict',
          icon: HugeIcons.strokeRoundedUserBlock01,
        ),
        FlexiyoContextMenuItem(
          id: 'block',
          label: _isProfileBlocked(profile) ? 'Unblock' : 'Block',
          icon: HugeIcons.strokeRoundedCircleSlash2,
        ),
        const FlexiyoContextMenuItem(
          id: 'report',
          label: 'Report',
          icon: HugeIcons.strokeRoundedMessageSquareWarning,
          destructive: true,
        ),
      ],
    ];

    final selected = await showFlexiyoContextMenu(
      context: context,
      anchor: anchor,
      align: FlexiyoContextMenuAlign.right,
      items: items,
    );
    if (!mounted || selected == null) return;

    switch (selected) {
      case 'about':
        _showAboutProfileDialog(profile);
      case 'remove_follower':
        await _removeFollower(profile);
      case 'copy_url':
        _copyProfileUrl(profile);
      case 'share':
        _shareProfile(profile);
      case 'restrict':
        await _toggleRestrictProfile(profile);
      case 'block':
        await _toggleBlockProfile(profile);
      case 'report':
        await showReportSheet(
          context,
          ref: ref,
          targetType: ReportTargetType.profile,
          targetId: profile.id,
          targetLabel: '@${profile.username}',
        );
    }
  }

  void _showAboutProfileDialog(UserProfile profile) {
    final created = profile.createdAt != null
        ? DateTime.fromMillisecondsSinceEpoch(profile.createdAt! * 1000)
        : null;
    showAppPopup<void>(
      context: context,
      maxWidth: 380,
      builder: (ctx) => AppPopup(
        title: 'About this profile',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Handle: @${profile.username}'),
              if (profile.basedIn?.isNotEmpty ?? false) ...[
                const SizedBox(height: FlexiyoSpacing.s6),
                Text('Based in: ${profile.basedIn}'),
              ],
              if (created != null) ...[
                const SizedBox(height: FlexiyoSpacing.s6),
                Text(
                  'Joined: ${created.year}-${created.month.toString().padLeft(2, '0')}-${created.day.toString().padLeft(2, '0')}',
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _removeFollower(UserProfile profile) async {
    try {
      await ref.read(apiServiceProvider).removeFollower(profile.id);
      if (!mounted) return;
      setState(() {
        _profile = profile.copyWith(isFollowedBy: false);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Removed @${profile.username} from followers')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not remove follower: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    ref.watch(chatsProvider);
    final profile = _profile;
    if (widget.isVisible && profile != null) {
      syncBrowserProfilePath(profile.username);
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = Theme.of(context).scaffoldBackgroundColor;

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildTopBar(context, profile, auth, isDark, bgColor),
            Expanded(
              child: _loading && profile == null
                  ? _ProfileSkeleton(isDark: isDark)
                  : _error != null && profile == null
                      ? Center(
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: isDark ? Colors.white70 : Colors.black54,
                            ),
                          ),
                        )
                      : profile == null
                          ? Center(
                              child: Text(
                                'Profile unavailable',
                                style: TextStyle(
                                  color:
                                      isDark ? Colors.white70 : Colors.black54,
                                ),
                              ),
                            )
                          : RefreshIndicator(
                              onRefresh: () async {
                                await ProfileMediaCacheManager.evictUrls([
                                  profile.avatarUrl,
                                  profile.bannerUrl,
                                ]);
                                await _fetchById(profile.id);
                              },
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.only(bottom: 96),
                                physics: const AlwaysScrollableScrollPhysics(),
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 720),
                                    child: _buildProfileBody(
                                      context,
                                      profile,
                                      isDark,
                                    ),
                                  ),
                                ),
                              ),
                            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    UserProfile? profile,
    AuthState auth,
    bool isDark,
    Color bgColor,
  ) {
    final displayUsername = profile?.username;
    final isOwn = _isOwnProfile;
    final fgColor = Theme.of(context).colorScheme.onSurface;

    final usernameTitle = displayUsername != null
        ? InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: isOwn
                ? () => ProfileSwitcherSheet.show(
                      context,
                      onProfileSelected: (selected) {
                        if (widget.profileId == null) {
                          _fetchById(selected.id);
                        } else {
                          context.go('/${selected.username}');
                        }
                      },
                    )
                : null,
            child: Padding(
              padding: EdgeInsets.fromLTRB(isOwn ? 8 : 2, 6, 8, 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    displayUsername,
                    style: TextStyle(
                      color: fgColor,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (isOwn) ...[
                    const SizedBox(width: 4),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: fgColor.withValues(alpha: 0.75),
                      size: 20,
                    ),
                  ],
                ],
              ),
            ),
          )
        : const SizedBox.shrink();

    return Container(
      height: 60,
      color: bgColor,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: isOwn
          ? Row(
              children: [
                IconButton(
                  onPressed: null,
                  tooltip: 'Create',
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedPlus,
                    color: fgColor.withValues(alpha: 0.38),
                    size: 25,
                  ),
                ),
                Expanded(child: Center(child: usernameTitle)),
                IconButton(
                  onPressed: () => context.push('/settings'),
                  tooltip: 'Settings',
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedMenu01,
                    color: fgColor,
                    size: 25,
                  ),
                ),
              ],
            )
          : Row(
              children: [
                if (context.canPop())
                  IconButton(
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedArrowLeft02,
                      color: fgColor,
                      size: 24,
                    ),
                    onPressed: () => context.pop(),
                  ),
                usernameTitle,
                const Spacer(),
                if (profile != null)
                  IconButton(
                    key: _menuButtonKey,
                    onPressed: () => _openProfileMenu(profile),
                    tooltip: 'Profile options',
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedMoreVertical,
                      color: fgColor,
                      size: 24,
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _buildProfileBody(
    BuildContext context,
    UserProfile profile,
    bool isDark,
  ) {
    final isOwn = _isOwnProfile;
    final cs = Theme.of(context).colorScheme;
    final primaryText = cs.onSurface;
    const double bannerHeight = 164;
    const double avatarRadius = 52;
    const double cardVerticalPadding = 16;
    const double cardHalfHeight = avatarRadius + cardVerticalPadding;
    final bool isFollowOutlined = profile.isFollowing || profile.isRequested;
    final String followLabel = profile.isFollowing
        ? 'Following'
        : profile.isRequested
            ? 'Requested'
            : (profile.isFollowedBy ? 'Follow Back' : 'Follow');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            SizedBox(
              height: bannerHeight,
              width: double.infinity,
              child: CachedBanner(
                url: profile.bannerUrl,
                width: double.infinity,
                height: bannerHeight,
                fit: BoxFit.cover,
                placeholder: const BannerNetworkFallback(),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                bannerHeight - cardHalfHeight,
                16,
                0,
              ),
              child: _GlassProfileCard(
                isDark: isDark,
                padding: const EdgeInsets.all(cardVerticalPadding),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () => ProfileAvatarOverlay.show(
                        context,
                        profile: profile,
                        isOwnProfile: isOwn,
                        onEditAvatar: isOwn
                            ? () => _openEdit(autoPickAvatar: true)
                            : null,
                        onToggleFollow: isOwn ? null : _toggleFollow,
                      ),
                      child: ProfileAvatarImage(
                        username: profile.username,
                        avatarUrl: profile.avatarUrl,
                        radius: avatarRadius,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              _StatColumn(
                                count: profile.followersCount,
                                label: 'Followers',
                                primaryText: primaryText,
                                onTap: () => _openFollowSheet(
                                  profile,
                                  FollowListKind.followers,
                                ),
                              ),
                              _StatColumn(
                                count: profile.followingCount,
                                label: 'Following',
                                primaryText: primaryText,
                                onTap: () => _openFollowSheet(
                                  profile,
                                  FollowListKind.following,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: isOwn
                                ? [
                                    Expanded(
                                      child: _ActionPill(
                                        label: 'Edit Profile',
                                        backgroundColor: isDark
                                            ? Colors.white
                                                .withValues(alpha: 0.14)
                                            : Colors.black
                                                .withValues(alpha: 0.08),
                                        textColor: primaryText,
                                        onTap: _openEdit,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _ActionPill(
                                        label: 'Share Profile',
                                        backgroundColor: isDark
                                            ? Colors.white
                                                .withValues(alpha: 0.14)
                                            : Colors.black
                                                .withValues(alpha: 0.08),
                                        textColor: primaryText,
                                        onTap: () => _shareProfile(profile),
                                      ),
                                    ),
                                  ]
                                : [
                                    Expanded(
                                      child: _ActionPill(
                                        label: _isProfileBlocked(profile)
                                            ? 'Unblock'
                                            : followLabel,
                                        backgroundColor:
                                            !_isProfileBlocked(profile) &&
                                                    isFollowOutlined
                                                ? Colors.transparent
                                                : cs.primary,
                                        textColor:
                                            !_isProfileBlocked(profile) &&
                                                    isFollowOutlined
                                                ? primaryText
                                                : cs.onPrimary,
                                        borderColor:
                                            !_isProfileBlocked(profile) &&
                                                    isFollowOutlined
                                                ? cs.outlineVariant
                                                : null,
                                        onTap: _isProfileBlocked(profile)
                                            ? () => _toggleBlockProfile(profile)
                                            : _toggleFollow,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _ActionPill(
                                        label: _messageBusy ? '...' : 'Message',
                                        backgroundColor: isDark
                                            ? Colors.white
                                                .withValues(alpha: 0.14)
                                            : Colors.black
                                                .withValues(alpha: 0.08),
                                        textColor: primaryText,
                                        onTap: (_isProfileBlocked(profile) ||
                                                (profile.isPrivate &&
                                                    !profile.isFollowing))
                                            ? null
                                            : _openMessage,
                                      ),
                                    ),
                                  ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: profile.name?.isNotEmpty == true
                          ? profile.name!
                          : profile.username,
                      style: TextStyle(
                        color: primaryText,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (profile.pronouns?.isNotEmpty ?? false)
                      TextSpan(
                        text: ' ${profile.pronouns!.join('/')}',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '@${profile.username}',
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 13.5,
                ),
              ),
              if (profile.bioText?.isNotEmpty ?? false) ...[
                const SizedBox(height: 10),
                Text(
                  profile.bioText!,
                  style: TextStyle(
                    color: primaryText,
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                ),
              ],
              if (profile.bioWork?.isNotEmpty ?? false) ...[
                const SizedBox(height: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedWork,
                      size: 15,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        profile.bioWork!,
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (profile.bioLinks?.isNotEmpty ?? false) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: profile.bioLinks!.map((link) {
                    return InkWell(
                      onTap: () =>
                          confirmAndOpenExternalLink(context, link.url),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.link,
                            size: 14,
                            color: cs.primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            link.label,
                            style: TextStyle(
                              color: cs.primary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 22),
        if (!ref.watch(authProvider).isAuthenticated)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: _GlassProfileCard(
              isDark: isDark,
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 32,
                    color: primaryText.withValues(alpha: 0.65),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Log in or sign up to see more',
                    style: TextStyle(
                      color: primaryText,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Follow @${profile.username} and explore suggested profiles on Flexiyo.',
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 13,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: () => context.go('/login'),
                          child: const Text('Log in'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextButton(
                          onPressed: () => context.go('/register'),
                          child: const Text('Sign up'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          )
        else if (!isOwn && _isProfileBlocked(profile))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedCircleSlash2,
                    size: 52,
                    color: primaryText.withValues(alpha: 0.6),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'You have blocked this profile',
                    style: TextStyle(
                      color: primaryText,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Unblock to message or see suggestions.',
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 13,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          )
        else if (!_canViewFollowLists && !isOwn)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 52,
                    color: primaryText.withValues(alpha: 0.6),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'This account is private',
                    style: TextStyle(
                      color: primaryText,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Follow this account to see their followers, following, and suggestions.',
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 13,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          )
        else if (_suggestedProfiles.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Text(
                  'Suggested for you',
                  style: TextStyle(
                    color: primaryText,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: _openSuggestedForYou,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'See more',
                    style: TextStyle(
                      color: cs.primary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 224,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _suggestedProfiles.length + 1,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                if (index == _suggestedProfiles.length) {
                  return _SeeMoreSuggestionsCard(
                    isDark: isDark,
                    primaryText: primaryText,
                    onTap: _openSuggestedForYou,
                  );
                }
                final s = _suggestedProfiles[index];
                final isFollowing = _followedSuggestionIds.contains(s.id);
                final isRequested = _requestedSuggestionIds.contains(s.id);
                return _SuggestedProfileCard(
                  profile: s,
                  isDark: isDark,
                  primaryText: primaryText,
                  isFollowing: isFollowing,
                  isRequested: isRequested,
                  onTap: () => context.push('/${s.username}'),
                  onDismiss: () {
                    setState(() {
                      _suggestedProfiles = _suggestedProfiles
                          .where((item) => item.id != s.id)
                          .toList();
                    });
                  },
                  onFollowTap: () => _toggleSuggestionFollow(s),
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }
}

class _SuggestedProfileCard extends StatelessWidget {
  const _SuggestedProfileCard({
    required this.profile,
    required this.isDark,
    required this.primaryText,
    required this.isFollowing,
    required this.isRequested,
    required this.onTap,
    required this.onDismiss,
    required this.onFollowTap,
  });

  final SuggestedProfile profile;
  final bool isDark;
  final Color primaryText;
  final bool isFollowing;
  final bool isRequested;
  final VoidCallback onTap;
  final VoidCallback onDismiss;
  final VoidCallback onFollowTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final displayName = (profile.name != null && profile.name!.isNotEmpty)
        ? profile.name!
        : profile.username;
    final mutualSubtitle = profile.mutualCount > 0
        ? '${profile.mutualCount} mutual${profile.mutualCount == 1 ? '' : 's'}'
        : null;
    final isOutlined = isFollowing || isRequested;
    final followText = isFollowing
        ? 'Following'
        : isRequested
            ? 'Requested'
            : 'Follow';

    return Container(
      width: 164,
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Stack(
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
              child: Column(
                children: [
                  ProfileAvatarImage(
                    username: profile.username,
                    avatarUrl: profile.avatarUrl,
                    radius: 40,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: primaryText,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '@${profile.username}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 12,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (mutualSubtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      mutualSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 11,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const Spacer(),
                  SizedBox(
                    width: double.infinity,
                    height: 34,
                    child: OutlinedButton(
                      onPressed: onFollowTap,
                      style: OutlinedButton.styleFrom(
                        backgroundColor:
                            isOutlined ? Colors.transparent : cs.primary,
                        foregroundColor:
                            isOutlined ? primaryText : cs.onPrimary,
                        side: BorderSide(
                          color: isOutlined ? cs.outlineVariant : cs.primary,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        padding: EdgeInsets.zero,
                      ),
                      child: Text(
                        followText,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: InkResponse(
              onTap: onDismiss,
              radius: 16,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: primaryText.withValues(alpha: 0.65),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SeeMoreSuggestionsCard extends StatelessWidget {
  const _SeeMoreSuggestionsCard({
    required this.isDark,
    required this.primaryText,
    required this.onTap,
  });

  final bool isDark;
  final Color primaryText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 108,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: primaryText.withValues(alpha: 0.25),
                  ),
                ),
                child: Icon(
                  Icons.arrow_forward_rounded,
                  size: 20,
                  color: primaryText,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'See more',
                style: TextStyle(
                  color: primaryText,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlassProfileCard extends StatelessWidget {
  const _GlassProfileCard({
    required this.isDark,
    required this.padding,
    required this.child,
  });

  final bool isDark;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tint = cs.surface.withValues(alpha: isDark ? 0.68 : 0.76);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.10);
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.40)
        : Colors.black.withValues(alpha: 0.10);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: tint,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: borderColor, width: 1.1),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _StatColumn extends StatelessWidget {
  const _StatColumn({
    required this.count,
    required this.label,
    required this.primaryText,
    required this.onTap,
  });

  final int count;
  final String label;
  final Color primaryText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Text(
                '$count',
                style: TextStyle(
                  color: primaryText,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.label,
    required this.backgroundColor,
    required this.textColor,
    required this.onTap,
    this.borderColor,
  });

  final String label;
  final Color backgroundColor;
  final Color textColor;
  final Color? borderColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null ? 0.45 : 1.0,
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Container(
            height: 36,
            alignment: Alignment.center,
            decoration: borderColor != null
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: borderColor!),
                  )
                : null,
            child: Text(
              label,
              style: TextStyle(
                color: textColor,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    const double bannerHeight = 164;
    const double avatarRadius = 52;
    const double cardVerticalPadding = 16;
    const double cardHalfHeight = avatarRadius + cardVerticalPadding;

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  const SkeletonBox(
                    width: double.infinity,
                    height: bannerHeight,
                    borderRadius: BorderRadius.zero,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      16,
                      bannerHeight - cardHalfHeight,
                      16,
                      0,
                    ),
                    child: _GlassProfileCard(
                      isDark: isDark,
                      padding: const EdgeInsets.all(cardVerticalPadding),
                      child: Row(
                        children: [
                          const SkeletonCircle(size: avatarRadius * 2),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                  children: List.generate(
                                    3,
                                    (_) => const Column(
                                      children: [
                                        SkeletonBox(width: 28, height: 18),
                                        SizedBox(height: 6),
                                        SkeletonBox(width: 48, height: 12),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    Expanded(
                                      child: SkeletonBox(
                                        height: 36,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: SkeletonBox(
                                        height: 36,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 170, height: 20),
                    SizedBox(height: 6),
                    SkeletonBox(width: 110, height: 14),
                    SizedBox(height: 12),
                    SkeletonBox(width: 260, height: 14),
                    SizedBox(height: 6),
                    SkeletonBox(width: 200, height: 14),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: SkeletonBox(width: 90, height: 18),
              ),
              const SizedBox(height: 12),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 2,
                  mainAxisSpacing: 2,
                ),
                itemCount: 6,
                itemBuilder: (_, __) => const SkeletonBox(
                  borderRadius: BorderRadius.zero,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
