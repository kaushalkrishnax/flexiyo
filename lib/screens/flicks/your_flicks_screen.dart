import 'dart:async';
import 'dart:typed_data';

import 'package:flexiyo/models/flick.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/flicks/flick_aperture_clipper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:share_plus/share_plus.dart';

class YourFlicksScreen extends ConsumerStatefulWidget {
  const YourFlicksScreen({super.key});

  @override
  ConsumerState<YourFlicksScreen> createState() => _YourFlicksScreenState();
}

class _YourFlicksScreenState extends ConsumerState<YourFlicksScreen> {
  final Map<String, Uint8List> _imageCache = {};
  List<FlickItem> _remoteFlicks = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRemoteFlicks());
  }

  Future<void> _loadRemoteFlicks() async {
    try {
      final api = ref.read(apiServiceProvider);
      final own = await api.getMyFlicks();
      if (!mounted) return;
      setState(() {
        _remoteFlicks = own;
        _loading = false;
      });
      for (final item in own) {
        if (!_imageCache.containsKey(item.id) && item.flickUrl.isNotEmpty) {
          unawaited(_fetchImage(item));
        }
      }
    } catch (e) {
      debugPrint('YourFlicks: failed to load remote flicks ($e)');
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _openFlickDetail(
    FlickItem item,
    Uint8List? bytes,
  ) async {
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => _YourFlickDetailScreen(
          item: item,
          bytes: bytes,
        ),
      ),
    );
    if (deleted == true && mounted) {
      setState(() {
        _remoteFlicks = _remoteFlicks.where((f) => f.id != item.id).toList();
      });
    }
  }

  Future<void> _fetchImage(FlickItem item) async {
    try {
      final bytes =
          await ref.read(apiServiceProvider).fetchFlickImageBytes(item.flickUrl);
      if (mounted && bytes.isNotEmpty) {
        setState(() => _imageCache[item.id] = bytes);
      }
    } catch (_) {}
  }

  static final List<String> _sectionOrder = [
    'Past 24 hours',
    'This Week',
    'Last Week',
    '1 week ago',
    '2 weeks ago',
    '3 weeks ago',
    '4 weeks ago',
    '1 month ago',
    '2 months ago',
    '3 months ago',
    '4 months ago',
    '5 months ago',
    '6 months ago',
    '7 months ago',
    '8 months ago',
    '9 months ago',
    '10 months ago',
    '11 months ago',
    '1 year ago',
    '2 years ago',
    '3 years ago',
    '4 years ago',
    '5 years ago',
    'Several Years Ago',
  ];

  String _bucketFor(int createdAtMs, DateTime now) {
    final created = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    final diff = now.difference(created);
    if (diff <= const Duration(hours: 24)) {
      return 'Past 24 hours';
    }
    final todayStart = DateTime(now.year, now.month, now.day);
    final thisWeekStart = todayStart.subtract(Duration(days: now.weekday - 1));
    if (!created.isBefore(thisWeekStart)) {
      return 'This Week';
    }
    final lastWeekStart = thisWeekStart.subtract(const Duration(days: 7));
    if (!created.isBefore(lastWeekStart)) {
      return 'Last Week';
    }
    final days = diff.inDays;
    if (days < 14) return '1 week ago';
    if (days < 21) return '2 weeks ago';
    if (days < 28) return '3 weeks ago';
    if (days < 30) return '4 weeks ago';

    final months = (now.year - created.year) * 12 +
        (now.month - created.month) -
        (now.day < created.day ? 1 : 0);
    if (months < 1) return '4 weeks ago';
    if (months == 1) return '1 month ago';
    if (months <= 11) return '$months months ago';

    final years = months ~/ 12;
    if (years == 1) return '1 year ago';
    if (years <= 5) return '$years years ago';
    return 'Several Years Ago';
  }

  List<_FlickSection> _buildSections(List<LocalSavedFlick> localEntries) {
    final now = DateTime.now();
    final seenIds = <String>{};
    final combined = <({FlickItem item, Uint8List? bytes})>[];

    for (final entry in localEntries) {
      if (seenIds.add(entry.item.id)) {
        combined.add((item: entry.item, bytes: entry.bytes));
      }
    }
    for (final item in _remoteFlicks) {
      if (seenIds.add(item.id)) {
        combined.add((item: item, bytes: _imageCache[item.id]));
      }
    }

    combined.sort((a, b) => b.item.createdAt.compareTo(a.item.createdAt));

    final grouped = <String, List<({FlickItem item, Uint8List? bytes})>>{};
    for (final entry in combined) {
      final bucket = _bucketFor(entry.item.createdAt, now);
      grouped.putIfAbsent(bucket, () => []).add(entry);
    }

    final sections = <_FlickSection>[];
    for (final title in _sectionOrder) {
      final items = grouped[title];
      if (items != null && items.isNotEmpty) {
        sections.add(
          _FlickSection(
            title: title,
            subtitle: title == 'Past 24 hours'
                ? 'Available for people to view'
                : null,
            items: items,
          ),
        );
      }
    }
    return sections;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final borderColor =
        isDark ? const Color(0xFF71717A) : const Color(0xFF9CA3AF);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedArrowLeft01,
                      color: colorScheme.onSurface,
                      size: 26,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      'Your Flicks',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colorScheme.onSurface,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  Tooltip(
                    message: 'Select Flicks',
                    child: IconButton(
                      onPressed: null,
                      icon: HugeIcon(
                        icon: HugeIcons.strokeRoundedTickets,
                        color: colorScheme.onSurface.withValues(alpha: 0.35),
                        size: 24,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ValueListenableBuilder<List<LocalSavedFlick>>(
                valueListenable: LocalFlickStore.entries,
                builder: (context, localEntries, _) {
                  final sections = _buildSections(localEntries);
                  if (_loading && sections.isEmpty) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (sections.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'No Flicks yet',
                              style: TextStyle(
                                color: colorScheme.onSurface,
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Flicks you share will appear here.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colorScheme.onSurfaceVariant,
                                fontSize: 13.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                    itemCount: sections.length,
                    itemBuilder: (context, sectionIndex) {
                      final section = sections[sectionIndex];
                      return Padding(
                        padding: EdgeInsets.only(
                          top: sectionIndex == 0 ? 4 : 20,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              section.title,
                              style: TextStyle(
                                color: colorScheme.onSurface,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (section.subtitle != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                section.subtitle!,
                                style: TextStyle(
                                  color: colorScheme.onSurfaceVariant,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: section.items.length,
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 12,
                                childAspectRatio: 1 / 1.15,
                              ),
                              itemBuilder: (context, itemIndex) {
                                final entry = section.items[itemIndex];
                                return _FlickGridTile(
                                  item: entry.item,
                                  bytes: entry.bytes,
                                  borderColor: borderColor,
                                  placeholderColor:
                                      colorScheme.surfaceContainerHighest,
                                  onTap: () =>
                                      _openFlickDetail(entry.item, entry.bytes),
                                );
                              },
                            ),
                          ],
                        ),
                      );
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

class _FlickSection {
  const _FlickSection({
    required this.title,
    required this.subtitle,
    required this.items,
  });

  final String title;
  final String? subtitle;
  final List<({FlickItem item, Uint8List? bytes})> items;
}

class _FlickGridTile extends StatelessWidget {
  const _FlickGridTile({
    required this.item,
    required this.bytes,
    required this.borderColor,
    required this.placeholderColor,
    required this.onTap,
  });

  final FlickItem item;
  final Uint8List? bytes;
  final Color borderColor;
  final Color placeholderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final top = item.topReaction;
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipPath(
            clipper: const FlickApertureClipper(),
            child: bytes != null
                ? Image.memory(
                    bytes!,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  )
                : Container(color: placeholderColor),
          ),
          IgnorePointer(
            child: CustomPaint(
              painter: FlickApertureBorderPainter(
                color: borderColor,
                strokeWidth: 1.8,
              ),
            ),
          ),
          if (top != null && top.count >= 1)
            Positioned(
              top: 26,
              right: 10,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(top.emoji, style: const TextStyle(fontSize: 12)),
                    const SizedBox(width: 3),
                    Text(
                      '${top.count}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _YourFlickDetailScreen extends ConsumerStatefulWidget {
  const _YourFlickDetailScreen({
    required this.item,
    required this.bytes,
  });

  final FlickItem item;
  final Uint8List? bytes;

  @override
  ConsumerState<_YourFlickDetailScreen> createState() =>
      _YourFlickDetailScreenState();
}

class _YourFlickDetailScreenState
    extends ConsumerState<_YourFlickDetailScreen> {
  static const List<String> _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  Uint8List? _bytes;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _bytes = widget.bytes;
    if (_bytes == null && widget.item.flickUrl.isNotEmpty) {
      unawaited(_loadBytes());
    }
  }

  Future<void> _loadBytes() async {
    try {
      final fetched = await ref
          .read(apiServiceProvider)
          .fetchFlickImageBytes(widget.item.flickUrl);
      if (mounted && fetched.isNotEmpty) {
        setState(() => _bytes = fetched);
      }
    } catch (_) {}
  }

  String _formatDateLabel(DateTime created, DateTime now) {
    final base = '${created.day} ${_months[created.month - 1]}';
    if (created.year != now.year) {
      return '$base, ${created.year}';
    }
    return base;
  }

  String _formatTimeLabel(DateTime created) {
    final hour12 = created.hour % 12 == 0 ? 12 : created.hour % 12;
    final min = created.minute.toString().padLeft(2, '0');
    final period = created.hour >= 12 ? 'pm' : 'am';
    return '$hour12:$min $period';
  }

  Future<void> _openTopMenu(BuildContext anchorContext) async {
    final selected = await showFlexiyoContextMenu(
      context: anchorContext,
      anchor: FlexiyoContextMenuAnchor.fromContext(anchorContext),
      align: FlexiyoContextMenuAlign.right,
      items: const [
        FlexiyoContextMenuItem(
          id: 'save',
          label: 'Save Photo',
          icon: HugeIcons.strokeRoundedDownload01,
        ),
        FlexiyoContextMenuItem(
          id: 'delete',
          label: 'Delete',
          icon: HugeIcons.strokeRoundedDelete01,
        ),
      ],
    );
    if (!mounted || selected == null) return;

    if (selected == 'save') {
      final bytes = _bytes;
      if (bytes == null) return;
      try {
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(
                bytes,
                mimeType: 'image/jpeg',
                name: 'flexiyo_flick_${widget.item.id}.jpg',
              ),
            ],
          ),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Could not save photo: $e')),
        );
      }
    } else if (selected == 'delete') {
      if (_deleting) return;
      setState(() => _deleting = true);
      try {
        if (!widget.item.id.startsWith('local_')) {
          await ref.read(apiServiceProvider).deleteFlick(widget.item.id);
        }
        LocalFlickStore.remove(widget.item.id);
        if (!mounted) return;
        Navigator.of(context).pop(true);
      } catch (e) {
        if (!mounted) return;
        setState(() => _deleting = false);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Delete failed: $e')),
        );
      }
    }
  }

  Future<void> _openReactorMenu(
    BuildContext anchorContext,
    FlickReactionItem reactor,
  ) async {
    final selected = await showFlexiyoContextMenu(
      context: anchorContext,
      anchor: FlexiyoContextMenuAnchor.fromContext(anchorContext),
      align: FlexiyoContextMenuAlign.right,
      items: const [
        FlexiyoContextMenuItem(
          id: 'restrict',
          label: 'Restrict',
          icon: HugeIcons.strokeRoundedUserBlock01,
        ),
        FlexiyoContextMenuItem(
          id: 'block',
          label: 'Block',
          icon: HugeIcons.strokeRoundedCircleSlash2,
        ),
        FlexiyoContextMenuItem(
          id: 'unfollow',
          label: 'Unfollow',
          icon: HugeIcons.strokeRoundedUserRemove01,
        ),
      ],
    );
    if (!mounted || selected == null) return;

    switch (selected) {
      case 'restrict':
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Restricted @${reactor.username}')),
        );
      case 'block':
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Blocked @${reactor.username}')),
        );
      case 'unfollow':
        try {
          await ref.read(apiServiceProvider).unfollowProfile(reactor.profileId);
          if (!mounted) return;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text('Unfollowed @${reactor.username}')),
          );
        } catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text('Unfollow failed: $e')),
          );
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final created =
        DateTime.fromMillisecondsSinceEpoch(widget.item.createdAt);
    final now = DateTime.now();
    final dateText = _formatDateLabel(created, now);
    final timeText = _formatTimeLabel(created);
    final reactions = widget.item.reactions;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedCancel01,
                      color: colorScheme.onSurface,
                      size: 26,
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        dateText,
                        style: TextStyle(
                          color: colorScheme.onSurface,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        timeText,
                        style: TextStyle(
                          color: colorScheme.onSurfaceVariant,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  Builder(
                    builder: (btnCtx) => IconButton(
                      tooltip: 'Options',
                      onPressed:
                          _deleting ? null : () => _openTopMenu(btnCtx),
                      icon: HugeIcon(
                        icon: HugeIcons.strokeRoundedMenuTwoLine,
                        color: colorScheme.onSurface,
                        size: 26,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 5,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: AspectRatio(
                    aspectRatio: 1 / 1.15,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipPath(
                          clipper: const FlickApertureClipper(),
                          child: _bytes != null
                              ? Image.memory(
                                  _bytes!,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                )
                              : Container(
                                  color: colorScheme.surfaceContainerHighest,
                                  child: const Center(
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              flex: 4,
              child: reactions.isEmpty
                  ? Center(
                      child: Text(
                        'No reactions yet',
                        style: TextStyle(
                          color: colorScheme.onSurfaceVariant,
                          fontSize: 13.5,
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                      itemCount: reactions.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final reactor = reactions[index];
                        return Row(
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                UserAvatar(
                                  username: reactor.username,
                                  avatarUrl: reactor.avatarUrl,
                                  radius: 22,
                                ),
                                Positioned(
                                  right: -3,
                                  bottom: -3,
                                  child: Container(
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      color: theme.scaffoldBackgroundColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: colorScheme.outlineVariant
                                            .withValues(alpha: 0.4),
                                        width: 1,
                                      ),
                                    ),
                                    child: Center(
                                      child: Text(
                                        reactor.emoji,
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    reactor.username,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: colorScheme.onSurface,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (reactor.name != null &&
                                      reactor.name!.trim().isNotEmpty) ...[
                                    const SizedBox(height: 1),
                                    Text(
                                      reactor.name!.trim(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: colorScheme.onSurfaceVariant,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Builder(
                              builder: (btnCtx) => IconButton(
                                onPressed: () =>
                                    _openReactorMenu(btnCtx, reactor),
                                tooltip: 'Options',
                                icon: HugeIcon(
                                  icon: HugeIcons.strokeRoundedMoreHorizontal,
                                  color: colorScheme.onSurface,
                                  size: 20,
                                ),
                              ),
                            ),
                          ],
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
