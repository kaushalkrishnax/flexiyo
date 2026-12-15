import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/suggested_profiles_cache.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

enum FollowListKind { mates, followers, following }

class FollowListSheet extends ConsumerStatefulWidget {
  const FollowListSheet({
    super.key,
    required this.profileId,
    required this.kind,
    this.initialProfiles,
    this.scrollController,
    this.sheetController,
  });

  final String profileId;
  final FollowListKind kind;
  final List<UserProfile>? initialProfiles;
  final ScrollController? scrollController;
  final DraggableScrollableController? sheetController;

  static Future<void> show(
    BuildContext context, {
    required String profileId,
    required FollowListKind kind,
    List<UserProfile>? initialProfiles,
  }) {
    final cs = Theme.of(context).colorScheme;
    final sheetController = DraggableScrollableController();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cs.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => DraggableScrollableSheet(
        controller: sheetController,
        initialChildSize: 0.48,
        minChildSize: 0.35,
        maxChildSize: 1.0,
        expand: false,
        builder: (_, scrollController) => FollowListSheet(
          profileId: profileId,
          kind: kind,
          initialProfiles: initialProfiles,
          scrollController: scrollController,
          sheetController: sheetController,
        ),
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
  bool _fetchedFromServer = false;
  bool _hasMore = true;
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
    final initial = widget.initialProfiles;
    if (initial != null && initial.isNotEmpty) {
      _items.addAll(initial);
      _loading = false;
      _hasMore = initial.length >= 5;
    } else {
      _load(reset: true);
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      if (_fetchedFromServer && _nextCursor == null) return;
      setState(() => _loadingMore = true);
    }

    try {
      final api = ref.read(apiServiceProvider);
      final cursor = (reset || !_fetchedFromServer) ? null : _nextCursor;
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
        if (reset) {
          _items.clear();
          _items.addAll(page.profiles);
        } else {
          final existingIds = _items.map((e) => e.id).toSet();
          for (final p in page.profiles) {
            if (existingIds.add(p.id)) {
              _items.add(p);
            }
          }
        }
        _fetchedFromServer = true;
        _nextCursor = page.nextCursor;
        _hasMore = page.nextCursor != null;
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
        final ownerId = ref.read(authProvider).activeProfile?.id ?? '';
        if (ownerId.isNotEmpty) {
          await SuggestedProfilesCache.instance.removeFollowed(
            ownerId,
            target.id,
          );
        }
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
    final cs = Theme.of(context).colorScheme;

    return Column(
      children: [
        const SizedBox(height: 10),
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: cs.onSurfaceVariant.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
          child: Row(
            children: [
              Text(
                _title,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(Icons.close, color: cs.onSurfaceVariant, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.4)),
        Expanded(
          child: _loading
              ? const Center(child: FlexiyoSpinner())
              : _error != null
                  ? Center(
                      child: Text(
                        _error!,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    )
                  : _items.isEmpty
                      ? Center(
                          child: Text(
                            'No ${_title.toLowerCase()} yet',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                        )
                      : NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            if (n is ScrollStartNotification ||
                                (n is ScrollUpdateNotification &&
                                    n.metrics.pixels > 4)) {
                              final sc = widget.sheetController;
                              if (sc != null &&
                                  sc.isAttached &&
                                  sc.size < 0.98) {
                                sc.animateTo(
                                  1.0,
                                  duration: const Duration(milliseconds: 240),
                                  curve: Curves.easeOutCubic,
                                );
                              }
                            }
                            if (n.metrics.pixels >=
                                n.metrics.maxScrollExtent - 160) {
                              _load(reset: false);
                            }
                            return false;
                          },
                          child: ListView.builder(
                            controller: widget.scrollController,
                            itemCount: _items.length + (_loadingMore ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (index >= _items.length) {
                                return const Padding(
                                  padding: EdgeInsets.all(16),
                                  child:
                                      Center(child: FlexiyoSpinner(size: 22)),
                                );
                              }
                              final p = _items[index];
                              final isSelf = p.id == activeProfileId;
                              return ListTile(
                                onTap: () {
                                  Navigator.of(context).pop();
                                  context.push('/${p.username}');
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
                                  style: TextStyle(
                                    color: cs.onSurface,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  p.bioWork?.isNotEmpty == true
                                      ? '@${p.username} · ${p.bioWork}'
                                      : '@${p.username}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: cs.onSurfaceVariant),
                                ),
                                trailing: isSelf
                                    ? null
                                    : OutlinedButton(
                                        onPressed: () => _toggleFollow(index),
                                        style: OutlinedButton.styleFrom(
                                          backgroundColor: p.isFollowing
                                              ? Colors.transparent
                                              : const Color(0xFF1D9BF0),
                                          foregroundColor: p.isFollowing
                                              ? cs.onSurface
                                              : Colors.white,
                                          side: BorderSide(
                                            color: p.isFollowing
                                                ? cs.outlineVariant
                                                : const Color(0xFF1D9BF0),
                                          ),
                                          shape: const StadiumBorder(),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 6,
                                          ),
                                        ),
                                        child: Text(
                                          p.isFollowing
                                              ? 'Following'
                                              : 'Follow',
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
