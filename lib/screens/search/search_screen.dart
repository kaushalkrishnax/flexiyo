import 'dart:async';
import 'dart:convert';

import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  static const String _historyPrefsKey = 'flexiyo.search_history.v1';

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  int _searchSeq = 0;
  final Map<String, List<UserProfile>> _searchCache = {};
  String _query = '';
  bool _loading = false;
  List<UserProfile> _results = [];
  List<Map<String, String?>> _history = [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_historyPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw) as List<dynamic>;
      if (!mounted) return;
      setState(() {
        _history =
            decoded.map((e) => Map<String, String?>.from(e as Map)).toList();
      });
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_historyPrefsKey, jsonEncode(_history));
    } catch (_) {}
  }

  Future<void> _recordVisitedProfile(UserProfile profile) async {
    final entry = <String, String?>{
      'id': profile.id,
      'username': profile.username,
      'name': profile.name,
      'avatar_url': profile.avatarUrl,
    };
    setState(() {
      _history.removeWhere(
        (item) =>
            item['id'] == profile.id ||
            (item['username']?.toLowerCase() == profile.username.toLowerCase()),
      );
      _history.insert(0, entry);
      if (_history.length > 20) {
        _history = _history.sublist(0, 20);
      }
    });
    await _saveHistory();
  }

  Future<void> _removeHistoryItem(String id) async {
    setState(() {
      _history.removeWhere((item) => item['id'] == id);
    });
    await _saveHistory();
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
    final cacheKey = trimmed.toLowerCase();
    final cached = _searchCache[cacheKey];
    if (cached != null) {
      setState(() {
        _results = cached;
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    _debounce =
        Timer(const Duration(milliseconds: 180), () => _runSearch(trimmed));
  }

  Future<void> _runSearch(String query) async {
    final seq = ++_searchSeq;
    try {
      final list = await ref.read(apiServiceProvider).searchUsers(query);
      if (!mounted || seq != _searchSeq) return;
      final ownUserId = ref.read(authProvider).user?.id;
      final filtered = list.where((u) => u.userId != ownUserId).toList();
      _searchCache[query.toLowerCase()] = filtered;
      setState(() {
        _results = filtered;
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
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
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
                  ? (_history.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 80,
                                  height: 80,
                                  decoration: BoxDecoration(
                                    color: cs.primaryContainer,
                                    shape: BoxShape.circle,
                                  ),
                                  child: HugeIcon(
                                    icon: HugeIcons.strokeRoundedUserSearch01,
                                    size: 32,
                                    color: cs.onPrimaryContainer,
                                  ),
                                ),
                                const SizedBox(height: 20),
                                Text(
                                  'Discover people',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleLarge
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Search and explore profiles on Flexiyo.',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                ),
                                const SizedBox(height: 24),
                                FilledButton.icon(
                                  onPressed: () => _focusNode.requestFocus(),
                                  icon: const HugeIcon(
                                    icon: HugeIcons.strokeRoundedSearch01,
                                  ),
                                  label: const Text('Search profiles'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.only(bottom: 96),
                          itemCount: _history.length,
                          itemBuilder: (context, index) {
                            final item = _history[index];
                            final id = item['id'] ?? '';
                            final username = item['username'] ?? 'user';
                            final name = item['name'];
                            final avatarUrl = item['avatar_url'];
                            final displayName =
                                (name != null && name.trim().isNotEmpty)
                                    ? name.trim()
                                    : username;
                            return ListTile(
                              leading: CachedAvatar(
                                url: avatarUrl,
                                size: 44,
                                fallbackText: username,
                              ),
                              title: Text(
                                displayName,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text('@$username'),
                              trailing: IconButton(
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 20,
                                  color: cs.onSurfaceVariant,
                                ),
                                onPressed: () => _removeHistoryItem(id),
                              ),
                              onTap: () => context.push('/$username'),
                            );
                          },
                        ))
                  : _loading
                      ? const SingleChildScrollView(
                          child: ChatsSkeletonList(itemCount: 6),
                        )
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
                              padding: const EdgeInsets.only(bottom: 96),
                              itemCount: _results.length,
                              itemBuilder: (context, index) {
                                final profile = _results[index];
                                final displayName =
                                    (profile.name?.trim().isNotEmpty ?? false)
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
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600),
                                  ),
                                  subtitle: Text('@${profile.username}'),
                                  onTap: () async {
                                    await _recordVisitedProfile(profile);
                                    if (!context.mounted) return;
                                    context.push('/${profile.username}');
                                  },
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
