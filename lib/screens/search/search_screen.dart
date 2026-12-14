import 'dart:async';

import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  int _searchSeq = 0;
  String _query = '';
  bool _loading = false;
  List<UserProfile> _results = [];

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    setState(() => _query = value);
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _searchSeq++;
      setState(() {
        _loading = false;
        _results = [];
      });
      return;
    }
    setState(() => _loading = true);
    _debounce = Timer(const Duration(milliseconds: 280), () => _runSearch(trimmed));
  }

  Future<void> _runSearch(String query) async {
    final seq = ++_searchSeq;
    try {
      final list = await ref.read(apiServiceProvider).searchUsers(query);
      if (!mounted || seq != _searchSeq) return;
      final ownUserId = ref.read(authProvider).user?.id;
      setState(() {
        _results = list.where((u) => u.userId != ownUserId).toList();
        _loading = false;
      });
    } catch (_) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final trimmed = _query.trim();

    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'Search',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      fontSize: 22,
                      letterSpacing: -0.4,
                    ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: CompactSearchBar(
                controller: _controller,
                focusNode: _focusNode,
                hintText: 'Search people by username or name',
                onChanged: _onQueryChanged,
                onClear: () {
                  _controller.clear();
                  _onQueryChanged('');
                },
              ),
            ),
            Expanded(
              child: trimmed.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedSearch01,
                            size: 40,
                            color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Find people on Flexiyo',
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    )
                  : _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _results.isEmpty
                          ? Center(
                              child: Text(
                                'No profiles found for "$trimmed"',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            )
                          : ListView.builder(
                              itemCount: _results.length,
                              itemBuilder: (context, index) {
                                final profile = _results[index];
                                final displayName = (profile.name?.trim().isNotEmpty ?? false)
                                    ? profile.name!.trim()
                                    : profile.username;
                                return ListTile(
                                  leading: CachedAvatar(
                                    url: profile.avatarUrl,
                                    size: 44,
                                    fallbackText: profile.username,
                                  ),
                                  title: Text(
                                    displayName,
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  subtitle: Text('@${profile.username}'),
                                  trailing: const Icon(Icons.chevron_right_rounded),
                                  onTap: () => context.push('/${profile.username}'),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
