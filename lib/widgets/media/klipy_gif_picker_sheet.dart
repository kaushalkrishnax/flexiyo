import 'dart:async';
import 'dart:math' as math;

import 'package:flexiyo/services/cutout/ai_pack_service.dart';
import 'package:flexiyo/services/cutout/cutout_model_manager.dart';
import 'package:flexiyo/services/cutout/local_sticker_store.dart';
import 'package:flexiyo/services/cutout/sticker_cutout_service.dart';
import 'package:flexiyo/services/klipy_service.dart';
import 'package:flexiyo/services/music/itunes_music_service.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:flexiyo/widgets/media/cutout_creator_sheet.dart';
import 'package:flexiyo/widgets/media/music_browser_view.dart';
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hugeicons/hugeicons.dart';

sealed class KlipyPickerResult {
  const KlipyPickerResult();
}

class KlipyPickerGifResult extends KlipyPickerResult {
  const KlipyPickerGifResult({required this.gif, required this.query});
  final KlipyGif gif;
  final String query;
}

class KlipyPickerCutoutBytesResult extends KlipyPickerResult {
  const KlipyPickerCutoutBytesResult({required this.pngBytes});
  final Uint8List pngBytes;
}

class KlipyPickerCutoutRefResult extends KlipyPickerResult {
  const KlipyPickerCutoutRefResult({required this.cutout});
  final StickerCutoutRef cutout;
}

class KlipyPickerMusicResult extends KlipyPickerResult {
  const KlipyPickerMusicResult({required this.track});
  final MusicTrackRef track;
}

enum KlipyDrawerTab { stickers, gifs }

class KlipyMediaDrawer extends StatefulWidget {
  const KlipyMediaDrawer({
    super.key,
    required this.userId,
    required this.onPicked,
    required this.onClose,
    this.onExpandedChanged,
    this.initialTab = KlipyDrawerTab.stickers,
    this.service,
  });

  final String userId;
  final ValueChanged<KlipyPickerResult> onPicked;
  final VoidCallback onClose;
  final ValueChanged<bool>? onExpandedChanged;
  final KlipyDrawerTab initialTab;
  final KlipyService? service;

  @override
  KlipyMediaDrawerState createState() => KlipyMediaDrawerState();
}

class KlipyMediaDrawerState extends State<KlipyMediaDrawer>
    with SingleTickerProviderStateMixin {
  late final KlipyService _service = widget.service ?? KlipyService();
  late final AnimationController _heightController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  Animation<double>? _heightAnimation;
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  Timer? _debounce;
  late KlipyDrawerTab _tab = widget.initialTab;
  List<KlipyGif> _gifItems = const [];
  List<KlipyGif> _stickerItems = const [];
  List<StickerCutoutRef> _ownCutouts = const [];
  List<RecentStickerItem> _recentStickers = const [];
  bool _loadingKlipy = true;
  bool _loadingLocal = true;
  bool _inMusicView = false;
  static const double _defaultHeightFraction = 0.60;
  bool _expandedFull = false;
  bool _isDragging = false;
  bool _closing = false;
  String? _error;
  double _dragOffset = 0.0;

  double get _availableHeight =>
      MediaQuery.sizeOf(context).height -
      math.max(
        MediaQuery.paddingOf(context).top,
        MediaQuery.viewPaddingOf(context).top,
      );

  @override
  void initState() {
    super.initState();
    _heightController.addListener(() {
      if (mounted && _heightAnimation != null) setState(() {});
    });
    _heightController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        final shouldClose = _closing;
        setState(() {
          _heightAnimation = null;
          _closing = false;
        });
        if (shouldClose) widget.onClose();
      }
    });
    _searchFocus.addListener(_onSearchFocusChanged);
    LocalStickerStore.instance.revision.addListener(_loadLocalSections);
    _loadLocalSections();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadCurrentTab();
    });
  }

  double _currentHeight(double fullHeight) {
    final anim = _heightAnimation;
    if (anim != null) return anim.value.clamp(0.0, fullHeight);
    final baseHeight =
        _expandedFull ? fullHeight : fullHeight * _defaultHeightFraction;
    return (baseHeight - _dragOffset).clamp(0.0, fullHeight);
  }

  void _animateClose(double fullHeight) {
    if (_closing) return;
    final fromHeight = _currentHeight(fullHeight);
    _isDragging = false;
    _dragOffset = 0;
    _closing = true;
    _setExpandedFull(false);
    if (fromHeight <= 0.5) {
      _heightController.stop();
      _closing = false;
      widget.onClose();
      return;
    }
    _heightAnimation = Tween<double>(
      begin: fromHeight,
      end: 0.0,
    ).animate(CurvedAnimation(
      parent: _heightController,
      curve: Curves.easeOutCubic,
    ));
    _heightController.forward(from: 0);
  }

  void _animateHeightTo({
    required bool expanded,
    required double fullHeight,
  }) {
    final fromHeight = _currentHeight(fullHeight);
    final targetHeight =
        expanded ? fullHeight : fullHeight * _defaultHeightFraction;
    _isDragging = false;
    _dragOffset = 0;
    _closing = false;
    _setExpandedFull(expanded);
    if ((fromHeight - targetHeight).abs() < 0.5) {
      _heightController.stop();
      setState(() => _heightAnimation = null);
      return;
    }
    _heightAnimation = Tween<double>(
      begin: fromHeight,
      end: targetHeight,
    ).animate(CurvedAnimation(
      parent: _heightController,
      curve: Curves.easeOutCubic,
    ));
    _heightController.forward(from: 0);
  }

  void _stopHeightAnimationForDrag(double fullHeight) {
    final anim = _heightAnimation;
    if (anim == null) return;
    final current = anim.value.clamp(0.0, fullHeight);
    _heightController.stop();
    _heightAnimation = null;
    final baseHeight =
        _expandedFull ? fullHeight : fullHeight * _defaultHeightFraction;
    _dragOffset = baseHeight - current;
  }

  void _onSearchFocusChanged() {
    if (_searchFocus.hasFocus && !_expandedFull && mounted) {
      _animateHeightTo(expanded: true, fullHeight: _availableHeight);
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (!_inMusicView && notification.depth != 0) {
      return false;
    }

    if (notification is ScrollEndNotification) {
      if (_dragOffset != 0) {
        _snapDrawerAfterDrag(velocity: 0);
      }
      return false;
    }

    if (notification is OverscrollNotification && notification.overscroll < 0) {
      final fullHeight = _availableHeight;
      final defaultHeight = fullHeight * _defaultHeightFraction;
      final baseHeight = _expandedFull ? fullHeight : defaultHeight;
      setState(() {
        _stopHeightAnimationForDrag(fullHeight);
        _isDragging = true;
        _dragOffset = (_dragOffset - notification.overscroll).clamp(
          0.0,
          baseHeight,
        );
      });
      return false;
    }

    if (notification is! ScrollUpdateNotification ||
        notification.scrollDelta == null ||
        notification.scrollDelta == 0) {
      return false;
    }

    final delta = notification.scrollDelta!;
    if (delta < 0 && notification.metrics.pixels <= 0) {
      final fullHeight = _availableHeight;
      final defaultHeight = fullHeight * _defaultHeightFraction;
      final baseHeight = _expandedFull ? fullHeight : defaultHeight;
      setState(() {
        _stopHeightAnimationForDrag(fullHeight);
        _isDragging = true;
        _dragOffset = (_dragOffset - delta).clamp(0.0, baseHeight);
      });
    }
    return false;
  }

  void _handleDrawerDragUpdate(DragUpdateDetails details) {
    final fullHeight = _availableHeight;
    final defaultHeight = fullHeight * _defaultHeightFraction;
    final baseHeight = _expandedFull ? fullHeight : defaultHeight;
    setState(() {
      _stopHeightAnimationForDrag(fullHeight);
      _isDragging = true;
      final next = _dragOffset + details.delta.dy;
      final minDrag = _expandedFull ? 0.0 : -(fullHeight - defaultHeight);
      _dragOffset = next.clamp(minDrag, baseHeight);
    });
  }

  void _handleDrawerDragEnd(DragEndDetails details) {
    _snapDrawerAfterDrag(velocity: details.primaryVelocity ?? 0);
  }

  void _handleDrawerDragCancel() {
    if (!_isDragging && _dragOffset == 0) return;
    _animateHeightTo(expanded: _expandedFull, fullHeight: _availableHeight);
  }

  void _snapDrawerAfterDrag({required double velocity}) {
    final fullHeight = _availableHeight;
    final defaultHeight = fullHeight * _defaultHeightFraction;
    if (_expandedFull) {
      if (_dragOffset > 90 || velocity > 320) {
        _animateHeightTo(expanded: false, fullHeight: fullHeight);
      } else {
        _animateHeightTo(expanded: true, fullHeight: fullHeight);
      }
    } else if (_dragOffset < -(fullHeight - defaultHeight) * 0.25 ||
        velocity < -320) {
      _animateHeightTo(expanded: true, fullHeight: fullHeight);
    } else if (_dragOffset > 90 || velocity > 320) {
      _animateClose(fullHeight);
    } else {
      _animateHeightTo(expanded: false, fullHeight: fullHeight);
    }
  }

  @override
  void didUpdateWidget(covariant KlipyMediaDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab &&
        _tab != widget.initialTab) {
      _switchTab(widget.initialTab);
    }
  }

  @override
  void dispose() {
    LocalStickerStore.instance.revision.removeListener(_loadLocalSections);
    _searchFocus.removeListener(_onSearchFocusChanged);
    _searchFocus.dispose();
    _debounce?.cancel();
    _searchController.dispose();
    _heightController.dispose();
    super.dispose();
  }

  Future<void> _loadLocalSections() async {
    if (mounted) setState(() => _loadingLocal = true);
    final results = await Future.wait<dynamic>([
      StickerCutoutService.instance.fetchOwnCutouts(),
      LocalStickerStore.instance.loadRecents(),
    ]);
    if (!mounted) return;
    setState(() {
      _ownCutouts = results[0] as List<StickerCutoutRef>;
      _recentStickers = results[1] as List<RecentStickerItem>;
      _loadingLocal = false;
    });
  }

  void _switchTab(KlipyDrawerTab next) {
    if (_tab == next) return;
    setState(() {
      _tab = next;
      _error = null;
    });
    _loadCurrentTab();
  }

  Future<void> _loadCurrentTab() async {
    final q = _searchController.text.trim();
    if (q.isEmpty) {
      await _loadTrending();
    } else {
      await _runSearch(q);
    }
  }

  Future<void> _loadTrending() async {
    if (!_service.isConfigured) {
      setState(() {
        _loadingKlipy = false;
        _error = 'KLIPY_API_KEY is not configured.';
      });
      return;
    }
    setState(() {
      _loadingKlipy = true;
      _error = null;
    });
    try {
      if (_tab == KlipyDrawerTab.gifs) {
        final results = await _service.fetchTrending(
          userId: widget.userId,
        );
        if (!mounted) return;
        setState(() {
          _gifItems = results;
          _loadingKlipy = false;
        });
      } else {
        final results = await _service.fetchTrendingStickers(
          userId: widget.userId,
        );
        if (!mounted) return;
        setState(() {
          _stickerItems = results;
          _loadingKlipy = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingKlipy = false;
        _error =
            'Could not load ${_tab == KlipyDrawerTab.gifs ? 'GIFs' : 'Stickers'}: $e';
      });
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      final trimmed = value.trim();
      if (trimmed.isEmpty) {
        _loadTrending();
      } else {
        _runSearch(trimmed);
      }
    });
  }

  Future<void> _runSearch(String query) async {
    if (!_service.isConfigured) return;
    setState(() {
      _loadingKlipy = true;
      _error = null;
    });
    try {
      if (_tab == KlipyDrawerTab.gifs) {
        final results = await _service.search(
          userId: widget.userId,
          query: query,
        );
        if (!mounted) return;
        setState(() {
          _gifItems = results;
          _loadingKlipy = false;
        });
      } else {
        final results = await _service.searchStickers(
          userId: widget.userId,
          query: query,
        );
        if (!mounted) return;
        setState(() {
          _stickerItems = results;
          _loadingKlipy = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingKlipy = false;
        _error = 'Search failed: $e';
      });
    }
  }

  Future<void> _openCutoutCreator() async {
    if (AiPackService.isSupported) {
      await AiPackService.instance.initialize();
      final installed = await AiPackService.instance.refreshStatus();
      if (!installed) {
        if (!mounted) return;
        widget.onClose();
        context.push('/settings?highlight=ai-pack');
        return;
      }
      final initialBytes = await CutoutCreatorSheet.pickSourceImageBytes();
      if (initialBytes == null || initialBytes.isEmpty || !mounted) return;
      final created = await CutoutCreatorSheet.show(
        context,
        initialImageBytes: initialBytes,
      );
      if (!mounted) return;
      if (created != null && created.isNotEmpty) {
        _emitPicked(KlipyPickerCutoutBytesResult(pngBytes: created));
      }
      return;
    }

    await CutoutModelManager.instance.initialize();
    Uint8List? initialBytes;
    if (CutoutModelManager.instance.state.value is CutoutPackReady) {
      initialBytes = await CutoutCreatorSheet.pickSourceImageBytes();
      if (initialBytes == null || initialBytes.isEmpty || !mounted) return;
    }
    if (!mounted) return;
    final created = await CutoutCreatorSheet.show(
      context,
      initialImageBytes: initialBytes,
    );
    final createdPng = created;
    if (!mounted) return;
    if (createdPng != null && createdPng.isNotEmpty) {
      _emitPicked(
        KlipyPickerCutoutBytesResult(pngBytes: createdPng),
      );
    }
  }

  Future<void> _pickKlipySticker(KlipyGif sticker) async {
    unawaited(LocalStickerStore.instance.recordKlipySticker(sticker));
    _emitPicked(
      KlipyPickerGifResult(
        gif: sticker,
        query: _searchController.text.trim(),
      ),
    );
  }

  Future<void> _pickCutoutSticker(StickerCutoutRef cutout) async {
    unawaited(LocalStickerStore.instance.recordCutoutRecent(cutout.id));
    _emitPicked(
      KlipyPickerCutoutRefResult(cutout: cutout),
    );
  }

  void _emitPicked(KlipyPickerResult result) {
    _searchFocus.unfocus();
    widget.onPicked(result);
  }

  void _setExpandedFull(bool expanded) {
    if (_expandedFull == expanded) return;
    _expandedFull = expanded;
    widget.onExpandedChanged?.call(expanded);
  }

  bool clearSearchForBack() {
    if (_searchController.text.isEmpty) return false;
    _searchController.clear();
    _onQueryChanged('');
    _searchFocus.unfocus();
    setState(() {});
    _loadTrending();
    return true;
  }

  void collapseForBack() {
    if (!_expandedFull) return;
    _searchFocus.unfocus();
    _animateHeightTo(expanded: false, fullHeight: _availableHeight);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final drawerBg = isDark ? const Color(0xFF1B1C20) : cs.surfaceContainerLow;
    final fullHeight = _availableHeight;
    final effectiveHeight = _currentHeight(fullHeight);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxAvailable = constraints.maxHeight.isFinite
            ? math.min(fullHeight, constraints.maxHeight)
            : fullHeight;
        final clampedHeight = effectiveHeight.clamp(0.0, maxAvailable);
        final currentTopRadius =
            (clampedHeight >= maxAvailable - 1) ? 0.0 : 18.0;
        return Container(
          height: clampedHeight,
          padding: EdgeInsets.only(bottom: _expandedFull ? keyboardInset : 0),
          decoration: BoxDecoration(
            color: drawerBg,
            borderRadius:
                BorderRadius.vertical(top: Radius.circular(currentTopRadius)),
          ),
          child: SafeArea(
            top: false,
            bottom: true,
            child: Column(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragUpdate: _handleDrawerDragUpdate,
                  onVerticalDragEnd: _handleDrawerDragEnd,
                  onVerticalDragCancel: _handleDrawerDragCancel,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (_expandedFull) {
                            _animateHeightTo(
                              expanded: false,
                              fullHeight: _availableHeight,
                            );
                          } else {
                            _animateClose(_availableHeight);
                          }
                        },
                        child: SizedBox(
                          width: double.infinity,
                          height: 20,
                          child: Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(
                                color:
                                    cs.onSurfaceVariant.withValues(alpha: 0.35),
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (!_inMusicView)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          child: CompactSearchBar(
                            controller: _searchController,
                            focusNode: _searchFocus,
                            hintText: 'Search KLIPY',
                            onChanged: _onQueryChanged,
                            onClear: () {
                              setState(() {});
                              _loadTrending();
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _handleScrollNotification,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      child: _inMusicView
                          ? MusicBrowserView(
                              key: const ValueKey('music_browser'),
                              onVerticalDragUpdate: _handleDrawerDragUpdate,
                              onVerticalDragEnd: _handleDrawerDragEnd,
                              onVerticalDragCancel: _handleDrawerDragCancel,
                              onSearchFocus: () {
                                if (!_expandedFull && mounted) {
                                  _animateHeightTo(
                                    expanded: true,
                                    fullHeight: _availableHeight,
                                  );
                                }
                              },
                              onBack: () {
                                MusicPlaybackController.instance.stop();
                                setState(() => _inMusicView = false);
                              },
                              onSend: (track) => _emitPicked(
                                KlipyPickerMusicResult(track: track),
                              ),
                            )
                          : Column(
                              key: const ValueKey('klipy_browser'),
                              children: [
                                Expanded(
                                  child: _tab == KlipyDrawerTab.gifs
                                      ? _buildGifGrid(cs)
                                      : _buildStickersContent(cs, isDark),
                                ),
                                GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onVerticalDragUpdate: _handleDrawerDragUpdate,
                                  onVerticalDragEnd: _handleDrawerDragEnd,
                                  onVerticalDragCancel: _handleDrawerDragCancel,
                                  child: _buildBottomModeBar(cs, isDark),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStickersContent(ColorScheme cs, bool isDark) {
    final isSearching = _searchController.text.trim().isNotEmpty;

    return CustomScrollView(
      slivers: [
        if (!isSearching)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _QuickActionTile(
                    icon: HugeIcons.strokeRoundedVoucher,
                    label: 'Cutouts',
                    isDark: isDark,
                    onTap: _openCutoutCreator,
                  ),
                  _QuickActionTile(
                    icon: HugeIcons.strokeRoundedMusic02,
                    label: 'Music',
                    isDark: isDark,
                    onTap: () => setState(() => _inMusicView = true),
                  ),
                ],
              ),
            ),
          ),
        if (!isSearching && (_loadingLocal || _recentStickers.isNotEmpty)) ...[
          _sectionHeader('Recents', cs),
          if (_loadingLocal && _recentStickers.isEmpty)
            _skeletonStickerGrid(6)
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 1.0,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final recent = _recentStickers[index];
                    return switch (recent) {
                      RecentKlipySticker(:final sticker) => _StickerGridTile(
                          onTap: () => _pickKlipySticker(sticker),
                          child: Image.network(
                            sticker.previewUrl,
                            fit: BoxFit.contain,
                            loadingBuilder: (ctx, child, prog) => prog == null
                                ? child
                                : SkeletonBox(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                            errorBuilder: (_, __, ___) =>
                                const Icon(Icons.broken_image),
                          ),
                        ),
                      RecentCutoutSticker(:final cutout) => _StickerGridTile(
                          onTap: () => _pickCutoutSticker(cutout),
                          child: Image.network(
                            cutout.url,
                            fit: BoxFit.contain,
                            loadingBuilder: (ctx, child, prog) => prog == null
                                ? child
                                : SkeletonBox(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                            errorBuilder: (_, __, ___) =>
                                const Icon(Icons.broken_image),
                          ),
                        ),
                    };
                  },
                  childCount: _recentStickers.length.clamp(0, 6),
                ),
              ),
            ),
        ],
        if (!isSearching && (_loadingLocal || _ownCutouts.isNotEmpty)) ...[
          _sectionHeader('Your Stickers', cs),
          if (_loadingLocal && _ownCutouts.isEmpty)
            _skeletonStickerGrid(3)
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 1.0,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final st = _ownCutouts[index];
                    return _StickerGridTile(
                      onTap: () => _pickCutoutSticker(st),
                      child: Image.network(
                        st.url,
                        fit: BoxFit.contain,
                        loadingBuilder: (ctx, child, prog) => prog == null
                            ? child
                            : SkeletonBox(
                                borderRadius: BorderRadius.circular(12),
                              ),
                        errorBuilder: (_, __, ___) =>
                            const Icon(Icons.broken_image),
                      ),
                    );
                  },
                  childCount: _ownCutouts.length,
                ),
              ),
            ),
        ],
        if (!isSearching && (_loadingKlipy || _stickerItems.isNotEmpty))
          _sectionHeader('Trending', cs),
        if (_loadingKlipy && _stickerItems.isEmpty)
          _skeletonStickerGrid(9)
        else if (_error != null && _stickerItems.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.error, fontSize: 13),
                ),
              ),
            ),
          )
        else if (_stickerItems.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: Text('No stickers found')),
          )
        else
          ..._buildKlipyStickerSlivers(),
      ],
    );
  }

  List<Widget> _buildKlipyStickerSlivers() {
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.0,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final item = _stickerItems[index];
              return _StickerGridTile(
                onTap: () => _pickKlipySticker(item),
                child: Image.network(
                  item.previewUrl,
                  fit: BoxFit.contain,
                  loadingBuilder: (ctx, child, prog) => prog == null
                      ? child
                      : SkeletonBox(
                          borderRadius: BorderRadius.circular(12),
                        ),
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.broken_image),
                ),
              );
            },
            childCount: _stickerItems.length,
          ),
        ),
      ),
    ];
  }

  SliverPadding _skeletonStickerGrid(int count) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.0,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => SkeletonBox(
            borderRadius: BorderRadius.circular(14),
          ),
          childCount: count,
        ),
      ),
    );
  }

  SliverToBoxAdapter _sectionHeader(String title, ColorScheme cs) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            color: cs.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _buildGifGrid(ColorScheme cs) {
    if (_loadingKlipy && _gifItems.isEmpty) {
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 1.35,
        ),
        itemCount: 6,
        itemBuilder: (context, index) => SkeletonBox(
          borderRadius: BorderRadius.circular(12),
        ),
      );
    }
    if (_error != null && _gifItems.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.error, fontSize: 13),
          ),
        ),
      );
    }
    if (_gifItems.isEmpty) {
      return const Center(child: Text('No GIFs found'));
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final colCount = constraints.maxWidth >= 720
              ? 4
              : constraints.maxWidth >= 500
                  ? 3
                  : 2;
          const gap = 8.0;
          final colHeights = List<double>.filled(colCount, 0);
          final columns = List.generate(colCount, (_) => <KlipyGif>[]);

          for (final item in _gifItems) {
            final ratio = (item.width != null &&
                    item.height != null &&
                    item.width! > 0 &&
                    item.height! > 0)
                ? (item.width! / item.height!).clamp(0.45, 2.5)
                : 1.0;
            var targetCol = 0;
            for (var i = 1; i < colCount; i++) {
              if (colHeights[i] < colHeights[targetCol]) {
                targetCol = i;
              }
            }
            columns[targetCol].add(item);
            colHeights[targetCol] += (1 / ratio) + 0.08;
          }

          return NotificationListener<ScrollNotification>(
            onNotification: _handleScrollNotification,
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var c = 0; c < colCount; c++) ...[
                    if (c > 0) const SizedBox(width: gap),
                    Expanded(
                      child: Column(
                        children: [
                          for (final item in columns[c]) ...[
                            Padding(
                              padding: const EdgeInsets.only(bottom: gap),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => _emitPicked(
                                  KlipyPickerGifResult(
                                    gif: item,
                                    query: _searchController.text.trim(),
                                  ),
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: (item.width != null &&
                                          item.height != null &&
                                          item.width! > 0 &&
                                          item.height! > 0)
                                      ? AspectRatio(
                                          aspectRatio:
                                              item.width! / item.height!,
                                          child: Image.network(
                                            item.previewUrl,
                                            fit: BoxFit.cover,
                                            loadingBuilder: (ctx, child, prog) =>
                                                prog == null
                                                    ? child
                                                    : Container(
                                                        color: cs
                                                            .surfaceContainerHighest,
                                                      ),
                                            errorBuilder: (_, __, ___) =>
                                                Container(
                                              color: cs.surfaceContainerHighest,
                                              child: const Center(
                                                child:
                                                    Icon(Icons.broken_image),
                                              ),
                                            ),
                                          ),
                                        )
                                      : Image.network(
                                          item.previewUrl,
                                          fit: BoxFit.fitWidth,
                                          loadingBuilder: (ctx, child, prog) =>
                                              prog == null
                                                  ? child
                                                  : Container(
                                                      height: 120,
                                                      color: cs
                                                          .surfaceContainerHighest,
                                                    ),
                                          errorBuilder: (_, __, ___) =>
                                              Container(
                                            height: 120,
                                            color: cs.surfaceContainerHighest,
                                            child: const Center(
                                              child: Icon(Icons.broken_image),
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBottomModeBar(ColorScheme cs, bool isDark) {
    final activeColor = isDark ? Colors.white : cs.primary;
    final mutedColor = cs.onSurfaceVariant.withValues(alpha: 0.72);
    final disabledColor = cs.onSurfaceVariant.withValues(alpha: 0.35);

    return SizedBox(
      height: 50,
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedCat,
                size: 27,
                color: disabledColor,
              ),
            ),
          ),
          Expanded(
            child: InkWell(
              onTap: () => _switchTab(KlipyDrawerTab.stickers),
              child: Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedSticker,
                  size: 27,
                  color: _tab == KlipyDrawerTab.stickers
                      ? activeColor
                      : mutedColor,
                ),
              ),
            ),
          ),
          Expanded(
            child: InkWell(
              onTap: () => _switchTab(KlipyDrawerTab.gifs),
              child: Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedGif01,
                  size: 28,
                  color: _tab == KlipyDrawerTab.gifs ? activeColor : mutedColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    required this.icon,
    required this.label,
    required this.isDark,
    this.onTap,
  });

  final List<List<dynamic>> icon;
  final String label;
  final bool isDark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final boxColor = isDark
        ? const Color(0xFF282A30)
        : cs.surfaceContainerHighest.withValues(alpha: 0.75);

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: boxColor,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Center(
                child: HugeIcon(
                  icon: icon,
                  size: 24,
                  color: isDark ? Colors.white : cs.onSurface,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: cs.onSurface,
          ),
        ),
      ],
    );

    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: content,
    );
  }
}

class _StickerGridTile extends StatelessWidget {
  const _StickerGridTile({
    required this.onTap,
    required this.child,
  });

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: child,
      ),
    );
  }
}
