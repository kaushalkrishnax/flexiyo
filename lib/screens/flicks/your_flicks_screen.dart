import 'dart:async';
import 'dart:typed_data';

import 'package:flexiyo/models/flick.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/flicks/flick_aperture_clipper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';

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
      final auth = ref.read(authProvider);
      final myId = auth.activeProfile?.id ?? auth.user?.id;
      final fetched = await api.getFlicks();
      final own = myId == null
          ? fetched
          : fetched.where((f) => f.profileId == myId).toList();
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
                                  bytes: entry.bytes,
                                  borderColor: borderColor,
                                  placeholderColor:
                                      colorScheme.surfaceContainerHighest,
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
    required this.bytes,
    required this.borderColor,
    required this.placeholderColor,
  });

  final Uint8List? bytes;
  final Color borderColor;
  final Color placeholderColor;

  @override
  Widget build(BuildContext context) {
    return Stack(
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
      ],
    );
  }
}
