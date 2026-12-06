import 'package:flexiyo/core/emoji_reactions.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/widgets/conversation/avatar.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:flutter/material.dart';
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
      final next = [emoji, ...existing.where((e) => e != emoji)].take(12).toList();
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
  final GlobalKey _viewportKey = GlobalKey();
  final List<GlobalKey> _sectionKeys = List.generate(9, (_) => GlobalKey());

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
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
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

  void _scrollToSection(int index) {
    setState(() => _activeIndex = index);
    final ctx = _sectionKeys[index].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        alignment: 0.04,
      );
    }
  }

  void _updateActiveFromScroll() {
    final viewportBox =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewportBox == null || !viewportBox.hasSize) return;
    final viewportTop = viewportBox.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewportBox.size.height;
    final targetLine = viewportTop + viewportBox.size.height * 0.35;

    var bestIndex = _activeIndex;
    var bestDist = double.infinity;
    for (var i = 0; i < _sectionKeys.length; i++) {
      final ctx = _sectionKeys[i].currentContext;
      final box = ctx?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top <= targetLine && top >= viewportTop - 400) {
        final dist = (targetLine - top).abs();
        if (dist < bestDist) {
          bestDist = dist;
          bestIndex = i;
        }
      } else if (bestDist == double.infinity &&
          top >= viewportTop &&
          top <= viewportBottom) {
        bestDist = (top - viewportTop).abs();
        bestIndex = i;
      }
    }
    if (bestIndex != _activeIndex && mounted) {
      setState(() => _activeIndex = bestIndex);
    }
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

    final query = _query.trim().toLowerCase();

    return DraggableScrollableSheet(
      initialChildSize: 0.60,
      minChildSize: 0.35,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              Expanded(
                key: _viewportKey,
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n is ScrollUpdateNotification) {
                      _updateActiveFromScroll();
                    }
                    return false;
                  },
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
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
                      onChanged: (v) => setState(() => _query = v),
                    ),
                    const SizedBox(height: 16),
                    Row(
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
                            color: mutedColor.withValues(alpha: 0.55),
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _EmojiRowGrid(
                      emojis: EmojiReactionData.yourReactions,
                      selectedEmoji: widget.selectedEmoji,
                      onSelect: _selectEmoji,
                    ),
                    if (_recents.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      Container(
                        key: _sectionKeys[0],
                        child: Text(
                          'Recent',
                          style: TextStyle(
                            color: fgColor,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _EmojiRowGrid(
                        emojis: _recents.take(12).toList(),
                        selectedEmoji: widget.selectedEmoji,
                        onSelect: _selectEmoji,
                      ),
                    ] else
                      SizedBox.shrink(key: _sectionKeys[0]),
                    for (var i = 0; i < _sections.length; i++) ...[
                      if (query.isEmpty ||
                          _sections[i].title.toLowerCase().contains(query)) ...[
                        const SizedBox(height: 18),
                        Container(
                          key: _sectionKeys[i + 1],
                          child: Text(
                            _sections[i].title,
                            style: TextStyle(
                              color: fgColor,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        _EmojiRowGrid(
                          emojis: _sections[i].emojis,
                          selectedEmoji: widget.selectedEmoji,
                          onSelect: _selectEmoji,
                        ),
                      ] else
                        SizedBox.shrink(key: _sectionKeys[i + 1]),
                    ],
                  ],
                  ),
                ),
              ),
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
                      onTap: () => _scrollToSection(0),
                    ),
                    for (var i = 0; i < _sections.length; i++)
                      _CategoryNavIcon(
                        icon: _sections[i].icon,
                        selected: _activeIndex == i + 1,
                        activeBg: activePillBg,
                        activeColor: fgColor,
                        inactiveColor: mutedColor,
                        onTap: () => _scrollToSection(i + 1),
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

class _EmojiRowGrid extends StatelessWidget {
  const _EmojiRowGrid({
    required this.emojis,
    required this.selectedEmoji,
    required this.onSelect,
  });

  final List<String> emojis;
  final String? selectedEmoji;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedBg = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.black.withValues(alpha: 0.10);

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: emojis.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 6,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        childAspectRatio: 1.0,
      ),
      itemBuilder: (context, index) {
        final emoji = emojis[index];
        final isSelected = emoji == selectedEmoji;
        return InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: () => onSelect(emoji),
          child: Container(
            alignment: Alignment.center,
            decoration: isSelected
                ? BoxDecoration(color: selectedBg, shape: BoxShape.circle)
                : null,
            child: Text(
              emoji,
              style: const TextStyle(fontSize: 32),
            ),
          ),
        );
      },
    );
  }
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
    final muted =
        isDark ? const Color(0xFF8B98A5) : const Color(0xFF64748B);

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
