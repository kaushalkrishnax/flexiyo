import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/screens/profile/edit_profile_screen.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:flexiyo/widgets/profile/follow_list_sheet.dart';
import 'package:flexiyo/widgets/profile/profile_switcher_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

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
  bool _commateBusy = false;
  String? _error;

  static const Color _bgColor = Color(0xFF0A1017);
  static const Color _cardColor = Color(0xFF1C222B);
  static const Color _bentoColor = Color(0xFF1E242E);
  static const Color _followBlue = Color(0xFF1D9BF0);
  static const Color _commateGreen = Color(0xFF0F9D58);

  String? get _resolvedProfileId =>
      widget.profileId ?? ref.read(authProvider).activeProfile?.id;

  bool get _isOwnProfile {
    final auth = ref.read(authProvider);
    final id = _resolvedProfileId;
    if (id == null) return true;
    return auth.ownProfiles.any((p) => p.id == id);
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
      await ref.read(authProvider.notifier).refreshOwnProfiles();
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
    final nextFollowing = !p.isFollowing;
    final delta = nextFollowing ? 1 : -1;

    setState(() {
      _profile = p.copyWith(
        isFollowing: nextFollowing,
        followersCount: (p.followersCount + delta).clamp(0, 1 << 30),
      );
    });

    try {
      final api = ref.read(apiServiceProvider);
      final res = nextFollowing
          ? await api.followProfile(p.id)
          : await api.unfollowProfile(p.id);
      if (!mounted) return;
      setState(() {
        _profile = _profile?.copyWith(
          isFollowing: res['is_following'] == true,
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

  Future<void> _openCommate() async {
    final p = _profile;
    if (p == null || _commateBusy) return;
    setState(() => _commateBusy = true);
    try {
      final api = ref.read(apiServiceProvider);
      final conv = await api.createConversationWithProfile(p.id);
      await ref.read(chatsProvider.notifier).upsertConversation(conv);
      if (!mounted) return;
      context.go('/chats/${conv.id}');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open chat: $e')),
      );
    } finally {
      if (mounted) setState(() => _commateBusy = false);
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

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final profile = _profile;

    return Scaffold(
      backgroundColor: _bgColor,
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(context, profile, auth),
            Expanded(
              child: _loading && profile == null
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null && profile == null
                      ? Center(
                          child: Text(
                            _error!,
                            style: const TextStyle(color: Colors.white70),
                          ),
                        )
                      : profile == null
                          ? const Center(
                              child: Text(
                                'Profile unavailable',
                                style: TextStyle(color: Colors.white70),
                              ),
                            )
                          : RefreshIndicator(
                              onRefresh: () => _fetchById(profile.id),
                              child: SingleChildScrollView(
                                physics:
                                    const AlwaysScrollableScrollPhysics(),
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 720),
                                    child: _buildProfileBody(context, profile),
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
  ) {
    final displayUsername = profile?.username ?? auth.activeProfile?.username ?? '';
    final isOwn = _isOwnProfile;

    return Container(
      height: 54,
      color: _bgColor,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          if (context.canPop())
            IconButton(
              icon: const Icon(Icons.arrow_back, color: Colors.white, size: 22),
              onPressed: () => context.pop(),
            ),
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: isOwn
                ? () => ProfileSwitcherSheet.show(
                      context,
                      onProfileSelected: (selected) {
                        if (widget.profileId == null) {
                          _fetchById(selected.id);
                        } else {
                          context.go('/profile');
                        }
                      },
                    )
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ProfileAvatarImage(
                    username: displayUsername.isEmpty ? 'U' : displayUsername,
                    avatarUrl: profile?.avatarUrl,
                    radius: 16,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    displayUsername,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (isOwn) ...[
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: Colors.white70,
                      size: 18,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProfileBody(BuildContext context, UserProfile profile) {
    final isOwn = _isOwnProfile;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            SizedBox(
              height: 150,
              width: double.infinity,
              child: profile.bannerUrl != null && profile.bannerUrl!.isNotEmpty
                  ? Image.network(
                      profile.bannerUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const BannerNetworkFallback(),
                    )
                  : const BannerNetworkFallback(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 114, 16, 0),
              child: Container(
                decoration: BoxDecoration(
                  color: _cardColor,
                  borderRadius: BorderRadius.circular(22),
                ),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Row(
                  children: [
                    ProfileAvatarImage(
                      username: profile.username,
                      avatarUrl: profile.avatarUrl,
                      radius: 44,
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        children: [
                          Row(
                            children: [
                              _StatColumn(
                                count: profile.matesCount,
                                label: 'Mates',
                                onTap: () => FollowListSheet.show(
                                  context,
                                  profileId: profile.id,
                                  kind: FollowListKind.mates,
                                ),
                              ),
                              _StatColumn(
                                count: profile.followersCount,
                                label: 'Followers',
                                onTap: () => FollowListSheet.show(
                                  context,
                                  profileId: profile.id,
                                  kind: FollowListKind.followers,
                                ),
                              ),
                              _StatColumn(
                                count: profile.followingCount,
                                label: 'Following',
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
                                        backgroundColor: _followBlue,
                                        onTap: _openEdit,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _ActionPill(
                                        label: 'Share Profile',
                                        backgroundColor:
                                            const Color(0xFF28313E),
                                        onTap: () {
                                          Clipboard.setData(
                                            ClipboardData(
                                              text: '@${profile.username}',
                                            ),
                                          );
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            const SnackBar(
                                              content:
                                                  Text('Profile handle copied'),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ]
                                : [
                                    Expanded(
                                      child: _ActionPill(
                                        label: profile.isFollowing
                                            ? 'Following'
                                            : 'Follow',
                                        backgroundColor: profile.isFollowing
                                            ? Colors.transparent
                                            : _followBlue,
                                        borderColor: profile.isFollowing
                                            ? Colors.white30
                                            : null,
                                        onTap: _toggleFollow,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _ActionPill(
                                        label: _commateBusy
                                            ? '...'
                                            : 'Commate',
                                        backgroundColor: _commateGreen,
                                        onTap: _openCommate,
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
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile.name?.isNotEmpty == true
                          ? profile.name!
                          : profile.username,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '@${profile.username}',
                      style: const TextStyle(
                        color: Color(0xFF8B98A5),
                        fontSize: 13.5,
                      ),
                    ),
                    if ((profile.pronouns?.isNotEmpty ?? false) ||
                        (profile.originCountry?.isNotEmpty ?? false)) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (profile.pronouns?.isNotEmpty ?? false)
                            _TagChip(text: profile.pronouns!.join('/')),
                          if (profile.originCountry?.isNotEmpty ?? false)
                            _TagChip(text: profile.originCountry!),
                        ],
                      ),
                    ],
                    if (profile.bioText?.isNotEmpty ?? false) ...[
                      const SizedBox(height: 10),
                      Text(
                        profile.bioText!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          height: 1.4,
                        ),
                      ),
                    ],
                    if (profile.bioLinks?.isNotEmpty ?? false) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        children: profile.bioLinks!.map((link) {
                          return InkWell(
                            onTap: () async {
                              final uri = Uri.tryParse(link.url);
                              if (uri != null) {
                                await launchUrl(
                                  uri,
                                  mode: LaunchMode.externalApplication,
                                );
                              }
                            },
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
              const SizedBox(width: 14),
              Expanded(
                flex: 4,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: AspectRatio(
                            aspectRatio: 1,
                            child: _BentoTile(
                              color: _bentoColor,
                              child: _firstLinkTile(profile),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: AspectRatio(
                            aspectRatio: 1,
                            child: _BentoTile(
                              color: _bentoColor,
                              child: _originTile(profile),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 62,
                      width: double.infinity,
                      child: _BentoTile(
                        color: _bentoColor,
                        child: _designationTile(profile),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'Posts (${profile.postsCount})',
            style: const TextStyle(
              color: Colors.white,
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
                    color: Colors.white.withValues(alpha: 0.25),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'No posts yet',
                    style: TextStyle(
                      color: Color(0xFF8B98A5),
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
              color: const Color(0xFF28303B),
            ),
          ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget? _firstLinkTile(UserProfile profile) {
    final links = profile.bioLinks;
    if (links == null || links.isEmpty) return null;
    final first = links.first;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        final uri = Uri.tryParse(first.url);
        if (uri != null) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      },
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.open_in_new, color: _followBlue, size: 18),
              const SizedBox(height: 4),
              Text(
                first.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 10.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget? _originTile(UserProfile profile) {
    final country = profile.originCountry;
    if (country == null || country.isEmpty) return null;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.public, color: Colors.white70, size: 18),
            const SizedBox(height: 4),
            Text(
              country,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 10.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _designationTile(UserProfile profile) {
    final designation = profile.designation;
    if (designation == null || designation.isEmpty) return null;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Text(
          designation,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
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
    required this.onTap,
  });

  final int count;
  final String label;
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
                style: const TextStyle(
                  color: Colors.white,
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
    required this.onTap,
    this.borderColor,
  });

  final String label;
  final Color backgroundColor;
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
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF1E242E),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white70, fontSize: 11.5),
      ),
    );
  }
}

class _BentoTile extends StatelessWidget {
  const _BentoTile({required this.color, this.child});

  final Color color;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(14),
      ),
      child: child,
    );
  }
}
