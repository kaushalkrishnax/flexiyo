import 'dart:async';
import 'dart:math' as math;

import 'package:flexiyo/models/flick.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/flicks/flick_aperture_clipper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:share_plus/share_plus.dart';

const double _kSelectionBadgeSize = 24;
const double _kDetailCaptionOffsetFraction = 0.044;

class YourFlicksScreen extends ConsumerStatefulWidget {
  const YourFlicksScreen({super.key});

  @override
  ConsumerState<YourFlicksScreen> createState() => _YourFlicksScreenState();
}

class _YourFlicksScreenState extends ConsumerState<YourFlicksScreen> {
  final Map<String, Uint8List> _imageCache = {};
  final List<String> _selectionOrder = [];
  List<FlickItem> _remoteFlicks = const [];
  bool _loading = true;
  bool _selectionMode = false;
  bool _savingSelection = false;
  bool _deletingSelection = false;

  bool get _selectionBusy => _savingSelection || _deletingSelection;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRemoteFlicks());
  }

  Future<void> _loadRemoteFlicks() async {
    try {
      final api = ref.read(apiServiceProvider);
      final userId = ref.read(authProvider).user?.id;
      final deviceId = userId != null
          ? await ref.read(localChatKeyStoreProvider).readDeviceId(userId)
          : null;
      final rawOwn = await api.getMyFlicks(deviceId: deviceId);
      final own = userId != null && rawOwn.isNotEmpty
          ? await Future.wait(
              rawOwn.map(
                (f) => ref.read(flickCryptoProvider).decryptCaptionIfNeeded(
                      userId: userId,
                      item: f,
                    ),
              ),
            )
          : rawOwn;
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
          onCaptionUpdated: (nextCaption) {
            if (!mounted) return;
            setState(() {
              _remoteFlicks = [
                for (final f in _remoteFlicks)
                  if (f.id == item.id)
                    f.copyWith(
                      caption: nextCaption,
                      clearCaption: nextCaption == null,
                    )
                  else
                    f,
              ];
            });
          },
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
      final rawBytes = await ref
          .read(apiServiceProvider)
          .fetchFlickImageBytes(item.flickUrl);
      Uint8List bytes = rawBytes;
      if (item.isEncrypted) {
        final userId = ref.read(authProvider).user?.id;
        if (userId != null) {
          bytes = await ref.read(flickCryptoProvider).decryptMedia(
                userId: userId,
                item: item,
                encryptedBytes: rawBytes,
              );
        }
      }
      if (mounted && bytes.isNotEmpty) {
        setState(() => _imageCache[item.id] = bytes);
      }
    } catch (_) {}
  }

  void _toggleSelectionMode() {
    if (_selectionBusy) return;
    setState(() {
      if (_selectionMode) {
        _selectionMode = false;
        _selectionOrder.clear();
      } else {
        _selectionMode = true;
      }
    });
  }

  void _exitSelectionMode() {
    if (!_selectionMode) return;
    setState(() {
      _selectionMode = false;
      _selectionOrder.clear();
    });
  }

  void _enterSelectionModeWith(FlickItem item) {
    if (_selectionBusy) return;
    setState(() {
      _selectionMode = true;
      if (!_selectionOrder.contains(item.id)) {
        _selectionOrder.add(item.id);
      }
    });
  }

  void _toggleSelected(FlickItem item) {
    if (_selectionBusy) return;
    setState(() {
      if (!_selectionOrder.remove(item.id)) {
        _selectionOrder.add(item.id);
      }
    });
  }

  void _toggleSectionSelection(List<String> ids) {
    if (_selectionBusy || ids.isEmpty) return;
    setState(() {
      final allSelected = ids.every(_selectionOrder.contains);
      if (allSelected) {
        _selectionOrder.removeWhere(ids.contains);
      } else {
        for (final id in ids) {
          if (!_selectionOrder.contains(id)) {
            _selectionOrder.add(id);
          }
        }
      }
    });
  }

  List<({FlickItem item, Uint8List? bytes})> _collectEntries(
    List<LocalSavedFlick> localEntries,
  ) {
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
    return combined;
  }

  List<({FlickItem item, Uint8List? bytes})> _selectedEntries() {
    final byId = {
      for (final entry in _collectEntries(LocalFlickStore.entries.value))
        entry.item.id: entry,
    };
    return [
      for (final id in _selectionOrder)
        if (byId[id] != null) byId[id]!,
    ];
  }

  Future<void> _confirmDeleteSelected() async {
    if (_selectionOrder.isEmpty || _selectionBusy) return;
    final confirmed = await ConfirmPopup.show(
      context,
      title: 'Delete Flicks?',
      message:
          "Do you really want to delete the selected flicks? This action cannot be undone and you won't be able to restore them.",
      confirmLabel: 'Delete',
      cancelLabel: 'Cancel',
    );
    if (!confirmed || !mounted) return;
    await _deleteSelected();
  }

  Future<void> _deleteSelected() async {
    final entries = _selectedEntries();
    if (entries.isEmpty) {
      _exitSelectionMode();
      return;
    }

    setState(() => _deletingSelection = true);
    final deletedIds = <String>[];
    var failed = 0;

    for (final entry in entries) {
      try {
        if (!entry.item.id.startsWith('local_')) {
          await ref.read(apiServiceProvider).deleteFlick(entry.item.id);
        }
        LocalFlickStore.remove(entry.item.id);
        _imageCache.remove(entry.item.id);
        deletedIds.add(entry.item.id);
      } catch (_) {
        failed++;
      }
    }

    if (!mounted) return;
    setState(() {
      _deletingSelection = false;
      _remoteFlicks =
          _remoteFlicks.where((f) => !deletedIds.contains(f.id)).toList();
      _selectionMode = false;
      _selectionOrder.clear();
    });

    final messenger = ScaffoldMessenger.maybeOf(context);
    if (failed == 0) {
      final label = deletedIds.length == 1 ? 'flick' : 'flicks';
      messenger?.showSnackBar(
        SnackBar(content: Text('Deleted ${deletedIds.length} $label')),
      );
    } else {
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not delete $failed selected flicks')),
      );
    }
  }

  Future<void> _saveSelected() async {
    if (_selectionOrder.isEmpty ||
        _selectionOrder.length > 10 ||
        _selectionBusy) {
      return;
    }

    setState(() => _savingSelection = true);
    final entries = _selectedEntries();
    final files = <XFile>[];
    var failed = 0;

    for (final entry in entries) {
      Uint8List? bytes = entry.bytes;
      if ((bytes == null || bytes.isEmpty) && entry.item.flickUrl.isNotEmpty) {
        try {
          bytes = await ref
              .read(apiServiceProvider)
              .fetchFlickImageBytes(entry.item.flickUrl);
        } catch (_) {
          bytes = null;
        }
      }
      if (bytes == null || bytes.isEmpty) {
        failed++;
        continue;
      }
      files.add(
        XFile.fromData(
          bytes,
          mimeType: 'image/jpeg',
          name: 'flexiyo_flick_${entry.item.id}.jpg',
        ),
      );
    }

    if (!mounted) return;
    if (files.isEmpty) {
      setState(() => _savingSelection = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Could not save the selected flicks')),
      );
      return;
    }

    try {
      await SharePlus.instance.share(ShareParams(files: files));
      if (!mounted) return;
      setState(() {
        _savingSelection = false;
        _selectionMode = false;
        _selectionOrder.clear();
      });
      final label = files.length == 1 ? 'flick' : 'flicks';
      final suffix = failed == 0 ? '' : ', $failed skipped';
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Saved ${files.length} $label$suffix')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingSelection = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not save flicks: $e')),
      );
    }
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
    final combined = _collectEntries(localEntries);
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

    return PopScope(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectionMode) {
          _exitSelectionMode();
        }
      },
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Back',
                          onPressed: _selectionMode
                              ? _exitSelectionMode
                              : () => Navigator.of(context).pop(),
                          icon: HugeIcon(
                            icon: HugeIcons.strokeRoundedArrowLeft01,
                            color: colorScheme.onSurface,
                            size: 26,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            _selectionMode ? 'Select Flicks' : 'Your Flicks',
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
                          message: _selectionMode
                              ? 'Cancel selection'
                              : 'Select flicks',
                          child: IconButton(
                            onPressed:
                                _selectionBusy ? null : _toggleSelectionMode,
                            icon: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: _selectionMode
                                    ? colorScheme.primary
                                    : Colors.transparent,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: HugeIcon(
                                icon: HugeIcons.strokeRoundedTickets,
                                color: _selectionMode
                                    ? colorScheme.onPrimary
                                    : colorScheme.onSurface,
                                size: 22,
                              ),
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
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        if (sections.isEmpty) {
                          return Center(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 32),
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
                          padding: EdgeInsets.fromLTRB(
                            14,
                            4,
                            14,
                            _selectionMode ? 110 : 24,
                          ),
                          itemCount: sections.length,
                          itemBuilder: (context, sectionIndex) {
                            final section = sections[sectionIndex];
                            final sectionIds = [
                              for (final entry in section.items) entry.item.id,
                            ];
                            final allSectionSelected =
                                sectionIds.every(_selectionOrder.contains);
                            return Padding(
                              padding: EdgeInsets.only(
                                top: sectionIndex == 0 ? 4 : 20,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          section.title,
                                          style: TextStyle(
                                            color: colorScheme.onSurface,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      if (_selectionMode)
                                        _SectionSelectionBadge(
                                          isDark: isDark,
                                          allSelected: allSectionSelected,
                                          onTap: () => _toggleSectionSelection(
                                            sectionIds,
                                          ),
                                        ),
                                    ],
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
                                  const SizedBox(height: 2),
                                  GridView.builder(
                                    padding: EdgeInsets.zero,
                                    shrinkWrap: true,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    itemCount: section.items.length,
                                    gridDelegate:
                                        const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 3,
                                      crossAxisSpacing: 10,
                                      mainAxisSpacing: 4,
                                      childAspectRatio: 1 / 1.15,
                                    ),
                                    itemBuilder: (context, itemIndex) {
                                      final entry = section.items[itemIndex];
                                      final number = _selectionOrder
                                          .indexOf(entry.item.id);
                                      return _FlickGridTile(
                                        item: entry.item,
                                        bytes: entry.bytes,
                                        borderColor: borderColor,
                                        placeholderColor:
                                            colorScheme.surfaceContainerHighest,
                                        isDark: isDark,
                                        selectionMode: _selectionMode,
                                        selectionNumber:
                                            number >= 0 ? number + 1 : null,
                                        onTap: () {
                                          if (_selectionMode) {
                                            _toggleSelected(entry.item);
                                          } else {
                                            _openFlickDetail(
                                              entry.item,
                                              entry.bytes,
                                            );
                                          }
                                        },
                                        onLongPress: () =>
                                            _enterSelectionModeWith(entry.item),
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
              if (_selectionMode && _selectionOrder.isNotEmpty)
                Positioned(
                  left: 20,
                  right: 20,
                  bottom: 20,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IgnorePointer(
                        ignoring: _selectionOrder.length > 10,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          switchInCurve: Curves.easeOut,
                          switchOutCurve: Curves.easeOut,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                            opacity: animation,
                            child: ScaleTransition(
                              scale: animation,
                              child: child,
                            ),
                          ),
                          child: _selectionOrder.length <= 10
                              ? _FlickSelectionActionButton(
                                  key: const ValueKey('selection-save'),
                                  tooltip: 'Save selected flicks',
                                  backgroundColor:
                                      isDark ? Colors.white : Colors.black,
                                  iconColor:
                                      isDark ? Colors.black : Colors.white,
                                  icon: HugeIcons.strokeRoundedDownload01,
                                  busy: _savingSelection,
                                  onTap: _selectionBusy ? null : _saveSelected,
                                )
                              : const SizedBox.shrink(
                                  key: ValueKey('selection-save-hidden'),
                                ),
                        ),
                      ),
                      _FlickSelectionActionButton(
                        tooltip: 'Delete selected flicks',
                        backgroundColor: isDark ? Colors.white : Colors.black,
                        iconColor: colorScheme.error,
                        icon: HugeIcons.strokeRoundedDelete01,
                        busy: _deletingSelection,
                        onTap: _selectionBusy ? null : _confirmDeleteSelected,
                      ),
                    ],
                  ),
                ),
            ],
          ),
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
    required this.isDark,
    required this.selectionMode,
    required this.onTap,
    this.selectionNumber,
    this.onLongPress,
  });

  final FlickItem item;
  final Uint8List? bytes;
  final Color borderColor;
  final Color placeholderColor;
  final bool isDark;
  final bool selectionMode;
  final int? selectionNumber;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final top = item.topReaction;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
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
          if (selectionMode)
            Positioned(
              top: 2,
              right: 2,
              child: _FlickSelectionBadge(
                isDark: isDark,
                number: selectionNumber,
              ),
            ),
          if (top != null && top.count >= 1)
            Positioned(
              top: 26,
              right: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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

class _FlickSelectionBadge extends StatelessWidget {
  const _FlickSelectionBadge({
    required this.isDark,
    this.number,
    this.showCheck = false,
  });

  final bool isDark;
  final int? number;
  final bool showCheck;

  @override
  Widget build(BuildContext context) {
    final selected = number != null || showCheck;
    final foreground = isDark ? Colors.black : Colors.white;
    final ringColor = isDark ? Colors.white : Colors.black;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: _kSelectionBadgeSize,
      height: _kSelectionBadgeSize,
      decoration: BoxDecoration(
        color: selected
            ? (isDark ? Colors.white : Colors.black)
            : (isDark
                ? Colors.black.withValues(alpha: 0.38)
                : Colors.white.withValues(alpha: 0.62)),
        shape: BoxShape.circle,
        border: selected
            ? null
            : Border.all(
                color: ringColor.withValues(alpha: 0.92),
                width: 1.8,
              ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.16),
            blurRadius: 6,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: selected
          ? (showCheck
              ? HugeIcon(
                  icon: HugeIcons.strokeRoundedTick02,
                  color: foreground,
                  size: _kSelectionBadgeSize * 0.62,
                  strokeWidth: 2.6,
                )
              : Text(
                  '$number',
                  style: TextStyle(
                    color: foreground,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    height: 1,
                  ),
                ))
          : null,
    );
  }
}

class _SectionSelectionBadge extends StatelessWidget {
  const _SectionSelectionBadge({
    required this.isDark,
    required this.allSelected,
    required this.onTap,
  });

  final bool isDark;
  final bool allSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 40,
      child: InkResponse(
        onTap: onTap,
        radius: 20,
        customBorder: const CircleBorder(),
        child: Align(
          alignment: Alignment.centerRight,
          child: _FlickSelectionBadge(
            isDark: isDark,
            showCheck: allSelected,
          ),
        ),
      ),
    );
  }
}

class _FlickSelectionActionButton extends StatelessWidget {
  const _FlickSelectionActionButton({
    super.key,
    required this.tooltip,
    required this.backgroundColor,
    required this.iconColor,
    required this.icon,
    required this.onTap,
    this.busy = false,
  });

  final String tooltip;
  final Color backgroundColor;
  final Color iconColor;
  final List<List<dynamic>> icon;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: backgroundColor,
        shape: const CircleBorder(),
        elevation: 4,
        shadowColor: Colors.black.withValues(alpha: 0.3),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 58,
            height: 58,
            child: Center(
              child: busy
                  ? SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: iconColor,
                      ),
                    )
                  : HugeIcon(
                      icon: icon,
                      color: iconColor,
                      size: 26,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _YourFlickDetailScreen extends ConsumerStatefulWidget {
  const _YourFlickDetailScreen({
    required this.item,
    required this.bytes,
    required this.onCaptionUpdated,
  });

  final FlickItem item;
  final Uint8List? bytes;
  final ValueChanged<String?> onCaptionUpdated;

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
  late String _caption;

  @override
  void initState() {
    super.initState();
    _bytes = widget.bytes;
    _caption = widget.item.caption?.trim().toUpperCase() ?? '';
    if (_bytes == null && widget.item.flickUrl.isNotEmpty) {
      unawaited(_loadBytes());
    }
  }

  Future<void> _loadBytes() async {
    try {
      final rawFetched = await ref
          .read(apiServiceProvider)
          .fetchFlickImageBytes(widget.item.flickUrl);
      Uint8List fetched = rawFetched;
      if (widget.item.isEncrypted) {
        final userId = ref.read(authProvider).user?.id;
        if (userId != null) {
          fetched = await ref.read(flickCryptoProvider).decryptMedia(
                userId: userId,
                item: widget.item,
                encryptedBytes: rawFetched,
              );
        }
      }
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

  Future<void> _savePhoto() async {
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
  }

  Future<void> _openDetailActionsMenu(BuildContext anchorContext) async {
    final selected = await showFlexiyoContextMenu(
      context: anchorContext,
      anchor: FlexiyoContextMenuAnchor.fromContext(anchorContext),
      align: FlexiyoContextMenuAlign.right,
      items: const [
        FlexiyoContextMenuItem(
          id: 'save_photo',
          label: 'Save Photo',
          icon: HugeIcons.strokeRoundedDownload01,
        ),
        FlexiyoContextMenuItem(
          id: 'delete',
          label: 'Delete',
          icon: HugeIcons.strokeRoundedDelete01,
          destructive: true,
        ),
      ],
    );
    if (!mounted || selected == null) return;

    switch (selected) {
      case 'save_photo':
        await _savePhoto();
      case 'delete':
        await _confirmDeleteFlick();
    }
  }

  Future<void> _editCaption() async {
    if (_deleting) return;
    final controller = TextEditingController(text: _caption);
    final colorScheme = Theme.of(context).colorScheme;
    final accentBlue = colorScheme.primary;
    final cancelGrey = colorScheme.onSurfaceVariant;
    final result = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close caption editor',
      barrierColor: Colors.black.withValues(alpha: 0.80),
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (dialogContext, _, __) {
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(dialogContext).pop(
              controller.text.trim().toUpperCase(),
            ),
            child: SafeArea(
              child: Stack(
                children: [
                  Positioned(
                    top: 10,
                    left: 14,
                    right: 14,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          child: Text(
                            'Cancel',
                            style: TextStyle(
                              color: cancelGrey,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(
                            controller.text.trim().toUpperCase(),
                          ),
                          child: Text(
                            'Done',
                            style: TextStyle(
                              color: accentBlue,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: GestureDetector(
                        onTap: () {},
                        child: TextField(
                          controller: controller,
                          autofocus: true,
                          textAlign: TextAlign.center,
                          textCapitalization: TextCapitalization.characters,
                          textInputAction: TextInputAction.done,
                          maxLength: 30,
                          maxLines: 1,
                          cursorColor: Colors.white,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                          ),
                          inputFormatters: const [
                            _DetailCaptionLimitFormatter(
                              maxChars: 30,
                              maxWords: 15,
                            ),
                          ],
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            counterText: '',
                            hintText: 'ADD CAPTION',
                            hintStyle: TextStyle(
                              color: Colors.white38,
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                            ),
                          ),
                          onSubmitted: (val) => Navigator.of(dialogContext).pop(
                            val.trim().toUpperCase(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    controller.dispose();
    if (!mounted || result == null) return;
    final normalized = result.isNotEmpty ? result : null;
    setState(() => _caption = result);
    LocalFlickStore.updateCaption(widget.item.id, normalized);
    widget.onCaptionUpdated(normalized);
    if (!widget.item.id.startsWith('local_') &&
        !widget.item.id.startsWith('demo_')) {
      try {
        final userId = ref.read(authProvider).user?.id;
        if (widget.item.isEncrypted && userId != null) {
          if (normalized == null) {
            await ref.read(apiServiceProvider).updateFlickCaption(
                  widget.item.id,
                  '',
                  captionCiphertext: null,
                  captionNonce: null,
                  captionAuthTag: null,
                );
          } else {
            final enc = await ref.read(flickCryptoProvider).encryptCaptionUpdate(
                  userId: userId,
                  item: widget.item,
                  caption: normalized,
                );
            await ref.read(apiServiceProvider).updateFlickCaption(
                  widget.item.id,
                  normalized,
                  captionCiphertext: enc.ciphertext,
                  captionNonce: enc.nonce,
                  captionAuthTag: enc.authTag,
                  keyEpoch: enc.keyEpoch,
                );
          }
        } else {
          await ref
              .read(apiServiceProvider)
              .updateFlickCaption(widget.item.id, result);
        }
      } catch (e) {
        debugPrint('YourFlicks: caption update failed ($e)');
      }
    }
  }

  Future<void> _confirmDeleteFlick() async {
    if (_deleting) return;
    final confirmed = await ConfirmPopup.show(
      context,
      title: 'Delete Flick?',
      message:
          'Do you really want to delete this flick? Once deleted, it cannot be restored.',
      confirmLabel: 'Delete',
      cancelLabel: 'Cancel',
    );
    if (!confirmed || !mounted) return;
    await _deleteFlick();
  }

  Future<void> _deleteFlick() async {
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
    final created = DateTime.fromMillisecondsSinceEpoch(widget.item.createdAt);
    final now = DateTime.now();
    final dateText = _formatDateLabel(created, now);
    final timeText = _formatTimeLabel(created);
    final reactions = widget.item.reactions;
    final canEditCaption =
        now.difference(created) <= const Duration(hours: 24);
    final displayCaption = _caption.isNotEmpty
        ? _caption
        : (canEditCaption ? 'TAP TO ADD CAPTION' : '');

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: SizedBox(
                height: 54,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: HugeIcon(
                          icon: HugeIcons.strokeRoundedCancel01,
                          color: colorScheme.onSurface,
                          size: 26,
                        ),
                      ),
                    ),
                    Center(
                      child: Column(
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
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Builder(
                        builder: (buttonContext) => IconButton(
                          tooltip: 'More options',
                          onPressed: _deleting
                              ? null
                              : () => _openDetailActionsMenu(buttonContext),
                          icon: _deleting
                              ? SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: colorScheme.error,
                                  ),
                                )
                              : HugeIcon(
                                  icon: HugeIcons.strokeRoundedMenuTwoLine,
                                  color: colorScheme.onSurface,
                                  size: 26,
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              flex: 6,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: AspectRatio(
                    aspectRatio: 1 / 1.24,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipPath(
                          clipper: const FlickApertureClipper(),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final boxSize = Size(
                                constraints.maxWidth,
                                constraints.maxHeight,
                              );
                              final sq = flickSquircleBounds(boxSize);
                              final fillRect = Rect.fromLTRB(
                                sq.left,
                                boxSize.width * 0.145,
                                sq.right,
                                sq.bottom,
                              );
                              return Stack(
                                children: [
                                  Positioned.fromRect(
                                    rect: fillRect,
                                    child: _bytes != null
                                        ? Image.memory(
                                            _bytes!,
                                            fit: BoxFit.cover,
                                            gaplessPlayback: true,
                                          )
                                        : Container(
                                            color: colorScheme
                                                .surfaceContainerHighest,
                                            child: const Center(
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2.2,
                                              ),
                                            ),
                                          ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                        IgnorePointer(
                          child: CustomPaint(
                            painter: FlickApertureBorderPainter(
                              color: theme.brightness == Brightness.dark
                                  ? const Color(0xFF71717A)
                                  : const Color(0xFF9CA3AF),
                            ),
                          ),
                        ),
                        if (displayCaption.isNotEmpty)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _DetailCurvedCaptionPainter(
                                  text: displayCaption,
                                  isHint: _caption.isEmpty && canEditCaption,
                                  textColor: colorScheme.onSurface,
                                  isDark: theme.brightness == Brightness.dark,
                                ),
                              ),
                            ),
                          ),
                        if (canEditCaption)
                          Positioned.fill(
                            child: LayoutBuilder(
                              builder: (context, constraints) => Stack(
                                children: [
                                  Positioned(
                                    top: constraints.maxWidth * 1.04,
                                    bottom: 0,
                                    left: constraints.maxWidth * 0.08,
                                    right: constraints.maxWidth * 0.08,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.translucent,
                                      onTap: () => unawaited(_editCaption()),
                                    ),
                                  ),
                                ],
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

class _DetailCurvedCaptionPainter extends CustomPainter {
  const _DetailCurvedCaptionPainter({
    required this.text,
    required this.isHint,
    required this.textColor,
    required this.isDark,
  });

  final String text;
  final bool isHint;
  final Color textColor;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (text.isEmpty) return;
    final arc = buildFlickBottomCaptionPath(
      size,
      offsetFraction: _kDetailCaptionOffsetFraction,
    );
    final metrics = arc.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    var style = TextStyle(
      color: isHint ? textColor.withValues(alpha: 0.45) : textColor,
      fontSize: isHint ? 13.0 : 16.5,
      fontWeight: FontWeight.w700,
      letterSpacing: isHint ? 1.2 : 1.8,
      shadows: isDark
          ? const [Shadow(color: Colors.black54, blurRadius: 4)]
          : null,
    );

    List<TextPainter> layoutChars(TextStyle s) {
      final list = <TextPainter>[];
      for (final ch in text.characters) {
        final tp = TextPainter(
          text: TextSpan(text: ch, style: s),
          textDirection: TextDirection.ltr,
        )..layout();
        list.add(tp);
      }
      return list;
    }

    var painters = layoutChars(style);
    var totalWidth = painters.fold<double>(0.0, (sum, tp) => sum + tp.width);
    if (totalWidth > metric.length && totalWidth > 0) {
      final scale = (metric.length / totalWidth).clamp(0.72, 1.0);
      style = style.copyWith(
        fontSize: (style.fontSize ?? 16.5) * scale,
        letterSpacing: (style.letterSpacing ?? 1.8) * scale,
      );
      painters = layoutChars(style);
      totalWidth = painters.fold<double>(0.0, (sum, tp) => sum + tp.width);
    }

    var cursor = ((metric.length - totalWidth) / 2).clamp(0.0, metric.length);
    for (final tp in painters) {
      final mid = (cursor + tp.width / 2).clamp(0.0, metric.length);
      final tangent = metric.getTangentForOffset(mid);
      if (tangent != null) {
        final angle = math.atan2(tangent.vector.dy, tangent.vector.dx);
        canvas.save();
        canvas.translate(tangent.position.dx, tangent.position.dy);
        canvas.rotate(angle);
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        canvas.restore();
      }
      cursor += tp.width;
    }
  }

  @override
  bool shouldRepaint(covariant _DetailCurvedCaptionPainter oldDelegate) =>
      oldDelegate.text != text ||
      oldDelegate.isHint != isHint ||
      oldDelegate.textColor != textColor ||
      oldDelegate.isDark != isDark;
}

class _DetailCaptionLimitFormatter extends TextInputFormatter {
  const _DetailCaptionLimitFormatter({
    required this.maxChars,
    required this.maxWords,
  });

  final int maxChars;
  final int maxWords;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var text = newValue.text.replaceAll('\n', ' ').toUpperCase();
    final words = text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.length > maxWords) {
      return oldValue;
    }
    if (text.length > maxChars) {
      text = text.substring(0, maxChars);
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: newValue.selection.baseOffset.clamp(0, text.length),
      ),
    );
  }
}
