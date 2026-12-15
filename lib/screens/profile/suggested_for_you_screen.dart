import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/suggested_profiles_cache.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class SuggestedForYouScreen extends ConsumerStatefulWidget {
  const SuggestedForYouScreen({super.key});

  @override
  ConsumerState<SuggestedForYouScreen> createState() =>
      _SuggestedForYouScreenState();
}

class _SuggestedForYouScreenState extends ConsumerState<SuggestedForYouScreen> {
  List<SuggestedProfile> _items = const [];
  final Set<String> _followedIds = <String>{};
  final Set<String> _requestedIds = <String>{};
  final Set<String> _busyIds = <String>{};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ownerId = ref.read(authProvider).activeProfile?.id ?? '';
    final cached = await SuggestedProfilesCache.instance.getCached(ownerId);
    if (!mounted) return;
    setState(() {
      _items = cached;
      _loading = false;
    });
  }

  Future<void> _onFollowTap(SuggestedProfile p) async {
    if (_busyIds.contains(p.id)) return;
    final ownerId = ref.read(authProvider).activeProfile?.id ?? '';
    final isFollowing = _followedIds.contains(p.id);
    final isRequested = _requestedIds.contains(p.id);

    setState(() => _busyIds.add(p.id));
    try {
      final api = ref.read(apiServiceProvider);
      if (isFollowing || isRequested) {
        await api.unfollowProfile(p.id);
        if (!mounted) return;
        setState(() {
          _followedIds.remove(p.id);
          _requestedIds.remove(p.id);
        });
      } else {
        final res = await api.followProfile(p.id);
        if (ownerId.isNotEmpty) {
          await SuggestedProfilesCache.instance.removeFollowed(ownerId, p.id);
        }
        if (!mounted) return;
        setState(() {
          if (res['is_requested'] == true) {
            _requestedIds.add(p.id);
          } else {
            _followedIds.add(p.id);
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
        setState(() => _busyIds.remove(p.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: const FlexiyoAppBar(title: 'Suggested for you'),
      body: _loading
          ? const Center(child: FlexiyoSpinner())
          : _items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      'No suggestions available right now',
                      style:
                          TextStyle(color: cs.onSurfaceVariant, fontSize: 15),
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _items.length,
                  itemBuilder: (context, index) {
                    final p = _items[index];
                    final isFollowing = _followedIds.contains(p.id);
                    final isRequested = _requestedIds.contains(p.id);
                    final isOutlined = isFollowing || isRequested;
                    final label = isFollowing
                        ? 'Following'
                        : isRequested
                            ? 'Requested'
                            : 'Follow';
                    final title = (p.name != null && p.name!.isNotEmpty)
                        ? p.name!
                        : p.username;
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      onTap: () => context.push('/${p.username}'),
                      leading: ProfileAvatarImage(
                        username: p.username,
                        avatarUrl: p.avatarUrl,
                        radius: 24,
                      ),
                      title: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: cs.onSurface,
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '@${p.username}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                          if (p.mutualCount > 0)
                            Text(
                              '${p.mutualCount} mutual${p.mutualCount == 1 ? '' : 's'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                      trailing: OutlinedButton(
                        onPressed: () => _onFollowTap(p),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: isOutlined
                              ? Colors.transparent
                              : const Color(0xFF1D9BF0),
                          foregroundColor:
                              isOutlined ? cs.onSurface : Colors.white,
                          side: BorderSide(
                            color: isOutlined
                                ? cs.outlineVariant
                                : const Color(0xFF1D9BF0),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 8,
                          ),
                        ),
                        child: Text(
                          label,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
