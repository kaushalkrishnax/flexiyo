import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

enum FollowListKind { mates, followers, following }

class FollowListSheet extends ConsumerStatefulWidget {
  const FollowListSheet({
    super.key,
    required this.profileId,
    required this.kind,
  });

  final String profileId;
  final FollowListKind kind;

  static Future<void> show(
    BuildContext context, {
    required String profileId,
    required FollowListKind kind,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF151B24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        expand: false,
        builder: (_, __) => FollowListSheet(profileId: profileId, kind: kind),
      ),
    );
  }

  @override
  ConsumerState<FollowListSheet> createState() => _FollowListSheetState();
}

class _FollowListSheetState extends ConsumerState<FollowListSheet> {
  final List<UserProfile> _items = [];
  String? _nextCursor;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  String get _title {
    switch (widget.kind) {
      case FollowListKind.mates:
        return 'Mates';
      case FollowListKind.followers:
        return 'Followers';
      case FollowListKind.following:
        return 'Following';
    }
  }

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  Future<void> _load({bool reset = false}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      if (_loadingMore || _nextCursor == null) return;
      setState(() => _loadingMore = true);
    }

    try {
      final api = ref.read(apiServiceProvider);
      final cursor = reset ? null : _nextCursor;
      final page = switch (widget.kind) {
        FollowListKind.mates =>
          await api.getProfileMates(widget.profileId, cursor: cursor),
        FollowListKind.followers =>
          await api.getProfileFollowers(widget.profileId, cursor: cursor),
        FollowListKind.following =>
          await api.getProfileFollowing(widget.profileId, cursor: cursor),
      };
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(page.profiles);
        _nextCursor = page.nextCursor;
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  Future<void> _toggleFollow(int index) async {
    final target = _items[index];
    final nextFollowing = !target.isFollowing;
    setState(() {
      _items[index] = target.copyWith(isFollowing: nextFollowing);
    });
    try {
      final api = ref.read(apiServiceProvider);
      if (nextFollowing) {
        await api.followProfile(target.id);
      } else {
        await api.unfollowProfile(target.id);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _items[index] = target;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeProfileId = ref.watch(authProvider).activeProfile?.id;

    return Column(
      children: [
        const SizedBox(height: 10),
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.white24,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
          child: Row(
            children: [
              Text(
                _title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: Color(0x1FFFFFFF)),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Text(
                        _error!,
                        style: const TextStyle(color: Colors.white70),
                      ),
                    )
                  : _items.isEmpty
                      ? Center(
                          child: Text(
                            'No ${_title.toLowerCase()} yet',
                            style: const TextStyle(color: Colors.white54),
                          ),
                        )
                      : NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            if (n.metrics.pixels >=
                                n.metrics.maxScrollExtent - 160) {
                              _load(reset: false);
                            }
                            return false;
                          },
                          child: ListView.builder(
                            itemCount: _items.length + (_loadingMore ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (index >= _items.length) {
                                return const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Center(
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                );
                              }
                              final p = _items[index];
                              final isSelf = p.id == activeProfileId;
                              return ListTile(
                                onTap: () {
                                  Navigator.of(context).pop();
                                  context.push('/profile/${p.id}');
                                },
                                leading: ProfileAvatarImage(
                                  username: p.username,
                                  avatarUrl: p.avatarUrl,
                                  radius: 22,
                                ),
                                title: Text(
                                  p.name?.isNotEmpty == true
                                      ? p.name!
                                      : p.username,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  p.designation?.isNotEmpty == true
                                      ? '@${p.username} · ${p.designation}'
                                      : '@${p.username}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white54),
                                ),
                                trailing: isSelf
                                    ? null
                                    : OutlinedButton(
                                        onPressed: () => _toggleFollow(index),
                                        style: OutlinedButton.styleFrom(
                                          backgroundColor: p.isFollowing
                                              ? Colors.transparent
                                              : const Color(0xFF1D9BF0),
                                          foregroundColor: Colors.white,
                                          side: BorderSide(
                                            color: p.isFollowing
                                                ? Colors.white30
                                                : const Color(0xFF1D9BF0),
                                          ),
                                          shape: const StadiumBorder(),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 6,
                                          ),
                                        ),
                                        child: Text(
                                          p.isFollowing ? 'Following' : 'Follow',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                              );
                            },
                          ),
                        ),
        ),
      ],
    );
  }
}
