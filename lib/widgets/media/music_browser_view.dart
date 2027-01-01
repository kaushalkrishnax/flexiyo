import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flexiyo/services/music/itunes_music_service.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image/image.dart' as img;

class MusicBrowserView extends StatefulWidget {
  const MusicBrowserView({
    super.key,
    required this.onBack,
    required this.onSend,
    this.onSearchFocus,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.onVerticalDragCancel,
  });

  final VoidCallback onBack;
  final ValueChanged<MusicTrackRef> onSend;
  final VoidCallback? onSearchFocus;
  final GestureDragUpdateCallback? onVerticalDragUpdate;
  final GestureDragEndCallback? onVerticalDragEnd;
  final GestureDragCancelCallback? onVerticalDragCancel;

  @override
  State<MusicBrowserView> createState() => _MusicBrowserViewState();
}

class _MusicBrowserViewState extends State<MusicBrowserView> {
  final _service = ItunesMusicService();
  final _playback = MusicPlaybackController.instance;
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  Timer? _debounce;

  static const _vibeCategories = [
    'Trending',
    'Recents',
    'Bollywood',
    'Chill',
    'Pop',
    'Lo-Fi',
  ];

  String _selectedCategory = 'Trending';
  List<MusicTrackRef> _tracks = const [];
  MusicTrackRef? _selectedTrack;
  Color _miniPlayerTint = const Color(0xFF3E1826);
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(() {
      if (_searchFocus.hasFocus) widget.onSearchFocus?.call();
    });
    _loadCategory('Trending');
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadCategory(String category) async {
    setState(() {
      _selectedCategory = category;
      _loading = true;
      _error = null;
    });

    try {
      final List<MusicTrackRef> results;
      if (category == 'Recents') {
        results = await _service.loadRecents();
      } else if (category == 'Trending') {
        results = await _service.fetchTrending();
      } else {
        results = await _service.search(category);
      }
      if (!mounted) return;
      setState(() {
        _tracks = results;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load music: $e';
      });
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    setState(() {});
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _loadCategory(_selectedCategory);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 500), () {
      _runSearch(trimmed);
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() {});
    _loadCategory(_selectedCategory);
  }

  Future<void> _runSearch(String query) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await _service.search(query);
      if (!mounted) return;
      setState(() {
        _tracks = results;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Search failed: $e';
      });
    }
  }

  Future<void> _onTrackTap(MusicTrackRef track) async {
    setState(() => _selectedTrack = track);
    unawaited(_extractDominantTint(track.coverUrl, track.trackId));
    unawaited(_service.recordRecent(track));
    await _playback.playOrRestart(track);
  }

  Future<void> _extractDominantTint(String coverUrl, String trackId) async {
    if (coverUrl.isEmpty) return;
    final thumbUrl = coverUrl.replaceAll('600x600bb', '100x100bb');
    try {
      final resp = await Dio().get<List<int>>(
        thumbUrl,
        options: Options(responseType: ResponseType.bytes),
      );
      final decoded =
          img.decodeImage(Uint8List.fromList(resp.data ?? const []));
      if (decoded == null || !mounted || _selectedTrack?.trackId != trackId) {
        return;
      }
      int r = 0, g = 0, b = 0, count = 0;
      for (int y = 0; y < decoded.height; y += 4) {
        for (int x = 0; x < decoded.width; x += 4) {
          final px = decoded.getPixel(x, y);
          r += px.r.toInt();
          g += px.g.toInt();
          b += px.b.toInt();
          count++;
        }
      }
      if (count == 0) return;
      final base = Color.fromARGB(255, r ~/ count, g ~/ count, b ~/ count);
      final hsl = HSLColor.fromColor(base);
      final richDark = hsl
          .withSaturation((hsl.saturation * 1.15).clamp(0.25, 0.78))
          .withLightness(0.22)
          .toColor();
      if (mounted && _selectedTrack?.trackId == trackId) {
        setState(() => _miniPlayerTint = richDark);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? Colors.white : Colors.black;
    final isTyping = _searchController.text.isNotEmpty;

    return Column(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragUpdate: widget.onVerticalDragUpdate,
          onVerticalDragEnd: widget.onVerticalDragEnd,
          onVerticalDragCancel: widget.onVerticalDragCancel,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 44,
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      child: IconButton(
                        onPressed: widget.onBack,
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.chevron_left_rounded,
                          size: 28,
                          color: fg,
                        ),
                        tooltip: 'Back to stickers',
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: Text(
                          'Music',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                child: Row(
                  children: [
                    if (isTyping) ...[
                      IconButton(
                        onPressed: _clearSearch,
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 36, minHeight: 36),
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          size: 22,
                          color: fg,
                        ),
                        tooltip: 'Clear search',
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: CompactSearchBar(
                        controller: _searchController,
                        focusNode: _searchFocus,
                        hintText: 'Search...',
                        onChanged: _onQueryChanged,
                        onClear: _clearSearch,
                      ),
                    ),
                  ],
                ),
              ),
              if (!isTyping) ...[
                SizedBox(
                  height: 34,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    itemCount: _vibeCategories.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final cat = _vibeCategories[index];
                      final selected = _selectedCategory == cat;
                      return _FilterPill(
                        label: cat,
                        selected: selected,
                        isDark: isDark,
                        onTap: () => _loadCategory(cat),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              _loading
                  ? const _MusicSkeletonList()
                  : _error != null
                      ? GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onVerticalDragUpdate: widget.onVerticalDragUpdate,
                          onVerticalDragEnd: widget.onVerticalDragEnd,
                          onVerticalDragCancel: widget.onVerticalDragCancel,
                          child: Center(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              child: Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: cs.error, fontSize: 13),
                              ),
                            ),
                          ),
                        )
                      : _tracks.isEmpty
                          ? GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onVerticalDragUpdate: widget.onVerticalDragUpdate,
                              onVerticalDragEnd: widget.onVerticalDragEnd,
                              onVerticalDragCancel: widget.onVerticalDragCancel,
                              child: Center(
                                child: Text(
                                  _selectedCategory == 'Recents' && !isTyping
                                      ? 'No recent songs yet'
                                      : 'No songs found',
                                  style: TextStyle(color: cs.onSurfaceVariant),
                                ),
                              ),
                            )
                          : ValueListenableBuilder<MusicPlaybackState>(
                              valueListenable: _playback.state,
                              builder: (context, pb, _) {
                                return ListView.builder(
                                  padding: EdgeInsets.fromLTRB(
                                    14,
                                    0,
                                    14,
                                    _selectedTrack != null ? 86 : 12,
                                  ),
                                  itemCount: _tracks.length,
                                  itemBuilder: (context, index) {
                                    final track = _tracks[index];
                                    final isSelected =
                                        _selectedTrack?.trackId ==
                                            track.trackId;
                                    final isCurrent =
                                        pb.trackId == track.trackId;
                                    final isActive = isCurrent && pb.isActive;
                                    return _TrackRow(
                                      track: track,
                                      isSelected: isSelected,
                                      isCurrent: isCurrent,
                                      isPlaying: isActive,
                                      onTap: () => _onTrackTap(track),
                                      onDoubleTap: () {
                                        unawaited(_service.recordRecent(track));
                                        widget.onSend(track);
                                      },
                                    );
                                  },
                                );
                              },
                            ),
              if (_selectedTrack != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ValueListenableBuilder<MusicPlaybackState>(
                    valueListenable: _playback.state,
                    builder: (context, pb, _) {
                      final track = _selectedTrack!;
                      final isActive =
                          pb.trackId == track.trackId && pb.isActive;
                      return GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onVerticalDragUpdate: widget.onVerticalDragUpdate,
                        onVerticalDragEnd: widget.onVerticalDragEnd,
                        onVerticalDragCancel: widget.onVerticalDragCancel,
                        child: _MiniPlayerBar(
                          track: track,
                          tint: _miniPlayerTint,
                          isPlaying: isActive,
                          onTogglePlay: () => _playback.togglePlay(track),
                          onSend: () {
                            _playback.stop();
                            _searchFocus.unfocus();
                            FocusScope.of(context).unfocus();
                            setState(() => _selectedTrack = null);
                            unawaited(_service.recordRecent(track));
                            widget.onSend(track);
                          },
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = selected
        ? (isDark ? Colors.white : cs.primary)
        : (isDark
            ? const Color(0xFF282A2F)
            : cs.surfaceContainerHighest.withValues(alpha: 0.75));
    final fg = selected ? (isDark ? Colors.black : Colors.white) : cs.onSurface;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: fg,
          ),
        ),
      ),
    );
  }
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({
    required this.track,
    required this.isSelected,
    required this.isCurrent,
    required this.isPlaying,
    required this.onTap,
    required this.onDoubleTap,
  });

  final MusicTrackRef track;
  final bool isSelected;
  final bool isCurrent;
  final bool isPlaying;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const activeBlue = Color(0xFF38BDF8);
    final selectedBg = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 1.5),
      decoration: BoxDecoration(
        color: isSelected ? selectedBg : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(
                  track.coverUrl,
                  width: 48,
                  height: 48,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(
                    width: 48,
                    height: 48,
                    color: cs.surfaceContainerHighest,
                    child: const Icon(Icons.music_note_rounded, size: 22),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        if (isCurrent) ...[
                          _EqualizerBars(
                              animating: isPlaying, color: activeBlue),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: isCurrent ? activeBlue : cs.onSurface,
                            ),
                          ),
                        ),
                        if (track.isExplicit) ...[
                          const SizedBox(width: 6),
                          const _ExplicitBadge(),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${track.artist} • ${track.durationLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Opacity(
                opacity: 0.42,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.bookmark_border_rounded,
                    size: 22,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExplicitBadge extends StatelessWidget {
  const _ExplicitBadge();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: cs.onSurfaceVariant.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'E',
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          color: cs.onSurface,
          height: 1.1,
        ),
      ),
    );
  }
}

class _EqualizerBars extends StatefulWidget {
  const _EqualizerBars({required this.animating, required this.color});

  final bool animating;
  final Color color;

  @override
  State<_EqualizerBars> createState() => _EqualizerBarsState();
}

class _EqualizerBarsState extends State<_EqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );

  @override
  void initState() {
    super.initState();
    if (widget.animating) _ctrl.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _EqualizerBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animating && !_ctrl.isAnimating) {
      _ctrl.repeat(reverse: true);
    } else if (!widget.animating && _ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = widget.animating ? _ctrl.value : 0.4;
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _bar(4 + 8 * t),
            const SizedBox(width: 2),
            _bar(12 - 7 * t),
            const SizedBox(width: 2),
            _bar(5 + 6 * (1 - t)),
          ],
        );
      },
    );
  }

  Widget _bar(double h) => Container(
        width: 2.5,
        height: h,
        decoration: BoxDecoration(
          color: widget.color,
          borderRadius: BorderRadius.circular(2),
        ),
      );
}

class _MiniPlayerBar extends StatefulWidget {
  const _MiniPlayerBar({
    required this.track,
    required this.tint,
    required this.isPlaying,
    required this.onTogglePlay,
    required this.onSend,
  });

  final MusicTrackRef track;
  final Color tint;
  final bool isPlaying;
  final VoidCallback onTogglePlay;
  final VoidCallback onSend;

  @override
  State<_MiniPlayerBar> createState() => _MiniPlayerBarState();
}

class _MiniPlayerBarState extends State<_MiniPlayerBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );

  @override
  void initState() {
    super.initState();
    if (widget.isPlaying) _spin.repeat();
  }

  @override
  void didUpdateWidget(covariant _MiniPlayerBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!widget.isPlaying && _spin.isAnimating) {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final isPlaying = widget.isPlaying;
    final onTogglePlay = widget.onTogglePlay;
    final onSend = widget.onSend;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glassColor = isDark
        ? const Color(0xFF1C1C1E).withValues(alpha: 0.54)
        : const Color(0xFFF7F7FA).withValues(alpha: 0.62);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.white.withValues(alpha: 0.85);
    final outerStroke = isDark
        ? Colors.black.withValues(alpha: 0.35)
        : Colors.black.withValues(alpha: 0.06);
    final titleColor = isDark ? Colors.white : Colors.black;
    final subtitleColor = isDark
        ? Colors.white.withValues(alpha: 0.65)
        : Colors.black.withValues(alpha: 0.60);

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: outerStroke, width: 0.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.10),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: glassColor,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: borderColor, width: 1),
            ),
            child: Row(
              children: [
                RotationTransition(
                  turns: _spin,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.network(
                      track.coverUrl,
                      width: 40,
                      height: 40,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 40,
                        height: 40,
                        color: isDark ? Colors.white12 : Colors.black12,
                        child:
                            Icon(Icons.music_note_rounded, color: titleColor),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: titleColor,
                              ),
                            ),
                          ),
                          if (track.isExplicit) ...[
                            const SizedBox(width: 5),
                            const _ExplicitBadge(),
                          ],
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: subtitleColor,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: isPlaying ? 'Pause' : 'Play',
                  child: InkResponse(
                    onTap: onTogglePlay,
                    radius: 22,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: titleColor,
                        size: 32,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Send track',
                  child: InkWell(
                    onTap: onSend,
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: titleColor,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedArrowRight02,
                          color: isDark ? Colors.black : Colors.white,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MusicSkeletonList extends StatelessWidget {
  const _MusicSkeletonList();

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      itemCount: 7,
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            SkeletonBox(
              width: 48,
              height: 48,
              borderRadius: BorderRadius.circular(8),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(width: 150, height: 13),
                  SizedBox(height: 6),
                  SkeletonBox(width: 105, height: 11),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
