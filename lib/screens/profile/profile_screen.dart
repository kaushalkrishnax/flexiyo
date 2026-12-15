import 'dart:ui';

import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/screens/profile/edit_profile_screen.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/profile_media_cache.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/external_link_dialog.dart';
import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:flexiyo/widgets/profile/follow_list_sheet.dart';
import 'package:flexiyo/widgets/profile/image_cropper_dialog.dart';
import 'package:flexiyo/widgets/profile/profile_avatar_overlay.dart';
import 'package:flexiyo/widgets/profile/profile_switcher_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key, this.profileId});

  final String? profileId;

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  UserProfile? _profile;
  bool _loading = true;
  bool _followBusy = false;
  bool _messageBusy = false;
  String? _error;

  final GlobalKey _menuButtonKey = GlobalKey();

  static const Color _darkBg = Color(0xFF0A1017);
  static const Color _lightBg = Color(0xFFF8FAFC);
  static const Color _mutedColor = Color(0xFF8B98A5);
  static const Color _followBlue = Color(0xFF1D9BF0);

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
    _loadProfile();
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profileId != widget.profileId) {
      _loadProfile();
    }
  }

  Future<void> _loadProfile() async {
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
      final fetched = await ref.read(apiServiceProvider).getProfile(id);
      final ownIds = ref.read(authProvider).ownProfiles.map((p) => p.id);
      final isOwn = ownIds.contains(fetched.id);
      final withOwnership = isOwn
          ? fetched.copyWith(userId: ref.read(authProvider).user?.id)
          : fetched;
      await LocalDb.instance.upsertUserProfile(withOwnership.toDbRow());
      if (isOwn) {
        ref.read(authProvider.notifier).updateCachedProfile(withOwnership);
      }
      if (!mounted) return;
      setState(() {
        _profile = withOwnership;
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

  Future<void> _toggleFollow() async {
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

  Future<void> _openEdit() async {
    final p = _profile;
    if (p == null) return;
    final updated = await Navigator.of(context).push<UserProfile>(
      MaterialPageRoute(builder: (_) => EditProfileScreen(profile: p)),
    );
    if (updated != null && mounted) {
      setState(() => _profile = updated);
    }
  }

  Future<void> _pickAndUploadAvatar(UserProfile p) async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;
    final rawBytes = await picked.readAsBytes();
    if (!mounted) return;
    final croppedWebp = await ImageCropperDialog.show(
      context,
      imageBytes: rawBytes,
      aspectRatio: 1.0,
      title: 'Crop Avatar (1:1)',
      maxOutputWidth: 512,
    );
    if (croppedWebp == null || !mounted) return;
    try {
      final updated =
          await ref.read(apiServiceProvider).uploadProfileAvatar(p.id, croppedWebp);
      if (!mounted) return;
      setState(() => _profile = updated);
      ref.read(authProvider.notifier).updateCachedProfile(updated);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Avatar updated')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Upload failed: $e')),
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
        const FlexiyoContextMenuItem(
          id: 'restrict',
          label: 'Restrict',
          icon: HugeIcons.strokeRoundedUserBlock01,
        ),
        const FlexiyoContextMenuItem(
          id: 'block',
          label: 'Block',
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restricted @${profile.username}')),
        );
      case 'block':
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Blocked @${profile.username}')),
        );
      case 'report':
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Reported @${profile.username}')),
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
    final profile = _profile;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? _darkBg : _lightBg;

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
                                physics:
                                    const AlwaysScrollableScrollPhysics(),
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
    final fgColor = isDark ? Colors.white : const Color(0xFF0F172A);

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
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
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
    final primaryText = isDark ? Colors.white : const Color(0xFF0F172A);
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
                        onEditAvatar:
                            isOwn ? () => _pickAndUploadAvatar(profile) : null,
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
                                count: profile.postsCount,
                                label: 'Posts',
                                primaryText: primaryText,
                                onTap: () {},
                              ),
                              _StatColumn(
                                count: profile.followersCount,
                                label: 'Followers',
                                primaryText: primaryText,
                                onTap: () => FollowListSheet.show(
                                  context,
                                  profileId: profile.id,
                                  kind: FollowListKind.followers,
                                ),
                              ),
                              _StatColumn(
                                count: profile.followingCount,
                                label: 'Following',
                                primaryText: primaryText,
                                onTap: () => FollowListSheet.show(
                                  context,
                                  profileId: profile.id,
                                  kind: FollowListKind.following,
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
                                            ? Colors.white.withValues(alpha: 0.14)
                                            : Colors.black.withValues(alpha: 0.08),
                                        textColor: primaryText,
                                        onTap: _openEdit,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _ActionPill(
                                        label: 'Share Profile',
                                        backgroundColor: isDark
                                            ? Colors.white.withValues(alpha: 0.14)
                                            : Colors.black.withValues(alpha: 0.08),
                                        textColor: primaryText,
                                        onTap: () => _shareProfile(profile),
                                      ),
                                    ),
                                  ]
                                : [
                                    Expanded(
                                      child: _ActionPill(
                                        label: followLabel,
                                        backgroundColor: isFollowOutlined
                                            ? Colors.transparent
                                            : _followBlue,
                                        textColor: isFollowOutlined
                                            ? primaryText
                                            : Colors.white,
                                        borderColor: isFollowOutlined
                                            ? (isDark
                                                ? Colors.white30
                                                : Colors.black26)
                                            : null,
                                        onTap: _toggleFollow,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _ActionPill(
                                        label: _messageBusy ? '...' : 'Message',
                                        backgroundColor: isDark
                                            ? Colors.white.withValues(alpha: 0.14)
                                            : Colors.black.withValues(alpha: 0.08),
                                        textColor: primaryText,
                                        onTap: _openMessage,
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
                        style: const TextStyle(
                          color: _mutedColor,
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
                style: const TextStyle(
                  color: _mutedColor,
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
                    const HugeIcon(
                      icon: HugeIcons.strokeRoundedWork,
                      size: 15,
                      color: _mutedColor,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        profile.bioWork!,
                        style: const TextStyle(
                          color: _mutedColor,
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
                          const Icon(
                            Icons.link,
                            size: 14,
                            color: _followBlue,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            link.label,
                            style: const TextStyle(
                              color: _followBlue,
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
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'Posts (${profile.postsCount})',
            style: TextStyle(
              color: primaryText,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (profile.postsCount == 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
            child: Center(
              child: Column(
                children: [
                  Icon(
                    Icons.grid_on_rounded,
                    size: 40,
                    color: primaryText.withValues(alpha: 0.25),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'No posts yet',
                    style: TextStyle(
                      color: _mutedColor,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 2,
              mainAxisSpacing: 2,
            ),
            itemCount: profile.postsCount.clamp(0, 15),
            itemBuilder: (_, __) => Container(
              color: isDark ? const Color(0xFF28303B) : const Color(0xFFE2E8F0),
            ),
          ),
        const SizedBox(height: 24),
      ],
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
    final tint = isDark
        ? const Color(0xFF141B24).withValues(alpha: 0.64)
        : Colors.white.withValues(alpha: 0.72);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.85);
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
                style: const TextStyle(
                  color: Color(0xFF8B98A5),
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
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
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
