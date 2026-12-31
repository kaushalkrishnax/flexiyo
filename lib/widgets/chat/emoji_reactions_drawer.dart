import 'package:flexiyo/core/emoji_reactions.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:shared_preferences/shared_preferences.dart';

class EmojiReactionsDrawer extends StatefulWidget {
  const EmojiReactionsDrawer({super.key, this.selectedEmoji});

  final String? selectedEmoji;

  static const String _recentsKey = 'flexiyo.recent_reaction_emojis';

  static Future<void> recordRecent(String emoji) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getStringList(_recentsKey) ?? const [];
      final next =
          [emoji, ...existing.where((e) => e != emoji)].take(12).toList();
      await prefs.setStringList(_recentsKey, next);
    } catch (_) {}
  }

  static Future<String?> show(
    BuildContext context, {
    String? selectedEmoji,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => EmojiReactionsDrawer(selectedEmoji: selectedEmoji),
    );
  }

  @override
  State<EmojiReactionsDrawer> createState() => _EmojiReactionsDrawerState();
}

class _EmojiReactionsDrawerState extends State<EmojiReactionsDrawer> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  ScrollController? _activeScrollController;

  List<String> _recents = const [];
  String _query = '';
  int _activeIndex = 0;

  static const _sections = <_EmojiSectionSpec>[
    _EmojiSectionSpec(
      title: 'Smileys & people',
      icon: HugeIcons.strokeRoundedSmile,
      emojis: EmojiReactionData.smileysAndPeople,
    ),
    _EmojiSectionSpec(
      title: 'Animals & nature',
      icon: HugeIcons.strokeRoundedLeaf01,
      emojis: EmojiReactionData.animalsAndNature,
    ),
    _EmojiSectionSpec(
      title: 'Food & drink',
      icon: HugeIcons.strokeRoundedUtensils,
      emojis: EmojiReactionData.foodAndDrink,
    ),
    _EmojiSectionSpec(
      title: 'Activities',
      icon: HugeIcons.strokeRoundedBasketball01,
      emojis: EmojiReactionData.activities,
    ),
    _EmojiSectionSpec(
      title: 'Travel & places',
      icon: HugeIcons.strokeRoundedCar01,
      emojis: EmojiReactionData.travelAndPlaces,
    ),
    _EmojiSectionSpec(
      title: 'Objects',
      icon: HugeIcons.strokeRoundedBulb,
      emojis: EmojiReactionData.objects,
    ),
    _EmojiSectionSpec(
      title: 'Symbols',
      icon: HugeIcons.strokeRoundedCalculate,
      emojis: EmojiReactionData.symbols,
    ),
    _EmojiSectionSpec(
      title: 'Flags',
      icon: HugeIcons.strokeRoundedFlag01,
      emojis: EmojiReactionData.flags,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _loadRecents();
    _searchFocus.addListener(_onSearchFocusChanged);
  }

  @override
  void dispose() {
    _searchFocus.removeListener(_onSearchFocusChanged);
    _searchController.dispose();
    _searchFocus.dispose();
    _sheetController.dispose();
    super.dispose();
  }

  void _onSearchFocusChanged() {
    if (_searchFocus.hasFocus && _sheetController.isAttached) {
      _sheetController.animateTo(
        1.0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _loadRecents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(EmojiReactionsDrawer._recentsKey);
      if (saved != null && mounted) {
        setState(() => _recents = saved.take(12).toList());
      }
    } catch (_) {}
  }

  Future<void> _selectEmoji(String emoji) async {
    await EmojiReactionsDrawer.recordRecent(emoji);
    if (!mounted) return;
    Navigator.of(context).pop(emoji);
  }

  List<double> _computeSectionOffsets(double viewportWidth) {
    final contentWidth = (viewportWidth - 32).clamp(120.0, 2000.0);
    final cellSize = (contentWidth - 5 * 4) / 6;
    final rowStride = cellSize + 4;
    double gridHeight(int count) {
      if (count <= 0) return 0;
      final rows = (count + 5) ~/ 6;
      return rows * rowStride - 4;
    }

    var y = 0.0;
    y += 22 + 10 + gridHeight(EmojiReactionData.yourReactions.length);

    final offsets = <double>[];
    if (_recents.isNotEmpty) {
      y += 18;
      offsets.add(y);
      y += 22 + 10 + gridHeight(_recents.take(12).length);
    } else {
      offsets.add(y);
    }

    for (final section in _sections) {
      y += 18;
      offsets.add(y);
      y += 22 + 10 + gridHeight(section.emojis.length);
    }
    return offsets;
  }

  void _scrollToSection(int index, double viewportWidth) {
    setState(() => _activeIndex = index);
    final sc = _activeScrollController;
    if (sc == null || !sc.hasClients) return;
    final offsets = _computeSectionOffsets(viewportWidth);
    if (index < 0 || index >= offsets.length) return;
    final target = offsets[index].clamp(0.0, sc.position.maxScrollExtent);
    sc.animateTo(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
    );
  }

  void _updateActiveFromOffset(double offset, double viewportWidth) {
    final offsets = _computeSectionOffsets(viewportWidth);
    final probe = offset + 36;
    var best = 0;
    for (var i = 0; i < offsets.length; i++) {
      if (offsets[i] <= probe) {
        best = i;
      } else {
        break;
      }
    }
    if (best != _activeIndex && mounted) {
      setState(() => _activeIndex = best);
    }
  }

  SliverGrid _buildEmojiSliverGrid({
    required List<String> emojis,
    required String? selectedEmoji,
    required Color selectedBg,
  }) {
    return SliverGrid(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 6,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        childAspectRatio: 1.0,
      ),
      delegate: SliverChildBuilderDelegate(
        (context, index) {
          final emoji = emojis[index];
          final isSelected = emoji == selectedEmoji;
          return InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => _selectEmoji(emoji),
            child: Container(
              alignment: Alignment.center,
              decoration: isSelected
                  ? BoxDecoration(color: selectedBg, shape: BoxShape.circle)
                  : null,
              child: Text(emoji, style: const TextStyle(fontSize: 32)),
            ),
          );
        },
        childCount: emojis.length,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF171A1F) : Colors.white;
    final fgColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final mutedColor =
        isDark ? const Color(0xFF8B98A5) : const Color(0xFF64748B);
    final navBg = isDark ? const Color(0xFF1C2028) : const Color(0xFFF1F5F9);
    final activePillBg = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.10);
    final selectedBg = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.black.withValues(alpha: 0.10);
    final viewportWidth = MediaQuery.sizeOf(context).width;

    final query = _query.trim();
    final searchResults =
        query.isEmpty ? const <String>[] : EmojiReactionData.search(query);

    return DraggableScrollableSheet(
      controller: _sheetController,
      initialChildSize: 0.5,
      minChildSize: 0.25,
      maxChildSize: 1.0,
      snap: true,
      snapSizes: const [0.5, 1.0],
      snapAnimationDuration: const Duration(milliseconds: 180),
      shouldCloseOnMinExtent: true,
      expand: false,
      builder: (context, scrollController) {
        _activeScrollController = scrollController;
        return Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white24 : Colors.black26,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    CompactSearchBar(
                      controller: _searchController,
                      focusNode: _searchFocus,
                      hintText: 'Search',
                      showBackOnNonEmpty: true,
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n is ScrollUpdateNotification && query.isEmpty) {
                      _updateActiveFromOffset(
                        scrollController.offset,
                        viewportWidth,
                      );
                    }
                    return false;
                  },
                  child: SliverPaddingWrapper(
                    controller: scrollController,
                    slivers: query.isNotEmpty
                        ? [
                            if (searchResults.isEmpty)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 32),
                                  child: Center(
                                    child: Text(
                                      'No matching emojis',
                                      style: TextStyle(color: mutedColor),
                                    ),
                                  ),
                                ),
                              )
                            else ...[
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: Text(
                                    'Results',
                                    style: TextStyle(
                                      color: fgColor,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              _buildEmojiSliverGrid(
                                emojis: searchResults,
                                selectedEmoji: widget.selectedEmoji,
                                selectedBg: selectedBg,
                              ),
                            ],
                          ]
                        : [
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Row(
                                  children: [
                                    Text(
                                      'Your reactions',
                                      style: TextStyle(
                                        color: fgColor,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      'Customize',
                                      style: TextStyle(
                                        color:
                                            mutedColor.withValues(alpha: 0.55),
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            _buildEmojiSliverGrid(
                              emojis: EmojiReactionData.yourReactions,
                              selectedEmoji: widget.selectedEmoji,
                              selectedBg: selectedBg,
                            ),
                            if (_recents.isNotEmpty) ...[
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                      top: 18, bottom: 10),
                                  child: Text(
                                    'Recent',
                                    style: TextStyle(
                                      color: fgColor,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              _buildEmojiSliverGrid(
                                emojis: _recents.take(12).toList(),
                                selectedEmoji: widget.selectedEmoji,
                                selectedBg: selectedBg,
                              ),
                            ],
                            for (final section in _sections) ...[
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                      top: 18, bottom: 10),
                                  child: Text(
                                    section.title,
                                    style: TextStyle(
                                      color: fgColor,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              _buildEmojiSliverGrid(
                                emojis: section.emojis,
                                selectedEmoji: widget.selectedEmoji,
                                selectedBg: selectedBg,
                              ),
                            ],
                          ],
                  ),
                ),
              ),
              if (query.isEmpty)
                Container(
                  color: navBg,
                  padding: EdgeInsets.fromLTRB(
                    8,
                    8,
                    8,
                    8 + MediaQuery.paddingOf(context).bottom,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _CategoryNavIcon(
                        icon: HugeIcons.strokeRoundedClock01,
                        selected: _activeIndex == 0,
                        activeBg: activePillBg,
                        activeColor: fgColor,
                        inactiveColor: mutedColor,
                        onTap: () => _scrollToSection(0, viewportWidth),
                      ),
                      for (var i = 0; i < _sections.length; i++)
                        _CategoryNavIcon(
                          icon: _sections[i].icon,
                          selected: _activeIndex == i + 1,
                          activeBg: activePillBg,
                          activeColor: fgColor,
                          inactiveColor: mutedColor,
                          onTap: () => _scrollToSection(i + 1, viewportWidth),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class SliverPaddingWrapper extends StatelessWidget {
  const SliverPaddingWrapper({
    super.key,
    required this.controller,
    required this.slivers,
  });

  final ScrollController controller;
  final List<Widget> slivers;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      controller: controller,
      slivers: [
        for (final sliver in slivers)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: sliver,
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }
}

class _EmojiSectionSpec {
  const _EmojiSectionSpec({
    required this.title,
    required this.icon,
    required this.emojis,
  });

  final String title;
  final List<List<dynamic>> icon;
  final List<String> emojis;
}

class _CategoryNavIcon extends StatelessWidget {
  const _CategoryNavIcon({
    required this.icon,
    required this.selected,
    required this.activeBg,
    required this.activeColor,
    required this.inactiveColor,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final bool selected;
  final Color activeBg;
  final Color activeColor;
  final Color inactiveColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(7),
        decoration: selected
            ? BoxDecoration(
                color: activeBg,
                borderRadius: BorderRadius.circular(12),
              )
            : null,
        child: HugeIcon(
          icon: icon,
          size: 20,
          color: selected ? activeColor : inactiveColor,
        ),
      ),
    );
  }
}

class ReactionsDetailSheet extends ConsumerStatefulWidget {
  const ReactionsDetailSheet({
    super.key,
    required this.reactionMap,
    required this.otherProfileId,
    required this.otherUsername,
    required this.onRemoveOwnReaction,
  });

  final Map<String, String> reactionMap;
  final String otherProfileId;
  final String otherUsername;
  final VoidCallback onRemoveOwnReaction;

  static Future<void> show(
    BuildContext context, {
    required Map<String, String> reactionMap,
    required String otherProfileId,
    required String otherUsername,
    required VoidCallback onRemoveOwnReaction,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ReactionsDetailSheet(
        reactionMap: reactionMap,
        otherProfileId: otherProfileId,
        otherUsername: otherUsername,
        onRemoveOwnReaction: onRemoveOwnReaction,
      ),
    );
  }

  @override
  ConsumerState<ReactionsDetailSheet> createState() =>
      _ReactionsDetailSheetState();
}

class _ReactionsDetailSheetState extends ConsumerState<ReactionsDetailSheet> {
  final Map<String, UserProfile> _profiles = {};

  @override
  void initState() {
    super.initState();
    _loadProfiles();
  }

  Future<void> _loadProfiles() async {
    for (final uid in widget.reactionMap.keys) {
      try {
        final row = await LocalDb.instance.getUserProfile(uid);
        if (row != null) {
          if (mounted) {
            setState(() => _profiles[uid] = UserProfile.fromJson(row));
          }
          continue;
        }
        final fetched = await ref.read(apiServiceProvider).getProfile(uid);
        if (mounted) setState(() => _profiles[uid] = fetched);
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final myProfileId = auth.activeProfileId ?? '';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF171A1F) : Colors.white;
    final fg = isDark ? Colors.white : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF8B98A5) : const Color(0xFF64748B);

    final entries = widget.reactionMap.entries.toList()
      ..sort((a, b) {
        if (a.key == myProfileId) return -1;
        if (b.key == myProfileId) return 1;
        return 0;
      });

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        0,
        10,
        0,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: isDark ? Colors.white24 : Colors.black26,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Reactions',
            style: TextStyle(
              color: fg,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          ...entries.map((entry) {
            final isSelf = entry.key == myProfileId;
            final profile = _profiles[entry.key];
            final fallbackName = isSelf
                ? (auth.activeProfile?.name?.isNotEmpty == true
                    ? auth.activeProfile!.name!
                    : (auth.activeProfile?.username ?? 'You'))
                : (entry.key == widget.otherProfileId
                    ? widget.otherUsername
                    : 'User');
            final displayName = profile?.name?.isNotEmpty == true
                ? profile!.name!
                : (profile?.username.isNotEmpty == true
                    ? profile!.username
                    : fallbackName);
            final handle = profile?.username ??
                (isSelf
                    ? (auth.activeProfile?.username ?? 'you')
                    : widget.otherUsername);

            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: UserAvatar(username: handle, radius: 20),
              title: Text(
                displayName,
                style: TextStyle(
                  color: fg,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: isSelf
                  ? Text(
                      'Tap to remove',
                      style: TextStyle(color: muted, fontSize: 12.5),
                    )
                  : null,
              trailing: Text(
                entry.value,
                style: const TextStyle(fontSize: 24),
              ),
              onTap: () {
                Navigator.of(context).pop();
                if (isSelf) {
                  widget.onRemoveOwnReaction();
                } else {
                  context.push('/$handle');
                }
              },
            );
          }),
        ],
      ),
    );
  }
}
