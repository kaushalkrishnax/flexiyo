import 'dart:async';
import 'dart:typed_data';

import 'package:flexiyo/services/cutout/local_sticker_store.dart';
import 'package:flexiyo/services/klipy_service.dart';
import 'package:flexiyo/widgets/media/cutout_creator_sheet.dart';
import 'package:flexiyo/widgets/media/klipy_ad_view.dart';
import 'package:flutter/material.dart';

sealed class KlipyPickerResult {
  const KlipyPickerResult();
}

class KlipyPickerGifResult extends KlipyPickerResult {
  const KlipyPickerGifResult({required this.gif, required this.query});
  final KlipyGif gif;
  final String query;
}

class KlipyPickerLocalStickerResult extends KlipyPickerResult {
  const KlipyPickerLocalStickerResult({required this.pngBytes});
  final Uint8List pngBytes;
}

enum _KlipyTab { gifs, stickers }

class KlipyGifPickerSheet extends StatefulWidget {
  const KlipyGifPickerSheet({
    super.key,
    required this.userId,
    this.service,
  });

  final String userId;
  final KlipyService? service;

  static Future<KlipyPickerResult?> show(
    BuildContext context, {
    required String userId,
    KlipyService? service,
  }) {
    return showModalBottomSheet<KlipyPickerResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => KlipyGifPickerSheet(userId: userId, service: service),
    );
  }

  @override
  State<KlipyGifPickerSheet> createState() => _KlipyGifPickerSheetState();
}

class _KlipyGifPickerSheetState extends State<KlipyGifPickerSheet> {
  late final KlipyService _service = widget.service ?? KlipyService();
  final _searchController = TextEditingController();
  Timer? _debounce;
  _KlipyTab _tab = _KlipyTab.gifs;
  List<KlipyGridItem> _gifItems = const [];
  List<KlipyGif> _stickerItems = const [];
  List<LocalSticker> _localStickers = const [];
  bool _loading = true;
  String? _error;

  ({int minW, int maxW, int minH, int maxH}) _tileAdBounds() {
    final screenW = mounted ? MediaQuery.sizeOf(context).width : 400.0;
    final tileW = ((screenW - 40) / 2).clamp(120.0, 260.0);
    final tileH = (tileW / 1.35).clamp(90.0, 200.0);
    return (
      minW: (tileW * 0.8).round(),
      maxW: tileW.round(),
      minH: (tileH * 0.8).round(),
      maxH: tileH.round(),
    );
  }

  @override
  void initState() {
    super.initState();
    _loadLocalStickers();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadCurrentTab();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadLocalStickers() async {
    final list = await LocalStickerStore.instance.loadAll();
    if (!mounted) return;
    setState(() => _localStickers = list);
  }

  void _switchTab(_KlipyTab next) {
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
        _loading = false;
        _error = 'KLIPY_API_KEY is not configured.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_tab == _KlipyTab.gifs) {
        final bounds = _tileAdBounds();
        final results = await _service.fetchTrending(
          userId: widget.userId,
          adMinWidth: bounds.minW,
          adMaxWidth: bounds.maxW,
          adMinHeight: bounds.minH,
          adMaxHeight: bounds.maxH,
        );
        if (!mounted) return;
        setState(() {
          _gifItems = results;
          _loading = false;
        });
      } else {
        final results = await _service.fetchTrendingStickers(
          userId: widget.userId,
        );
        if (!mounted) return;
        setState(() {
          _stickerItems = results;
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load ${_tab == _KlipyTab.gifs ? 'GIFs' : 'Stickers'}: $e';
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
      _loading = true;
      _error = null;
    });
    try {
      if (_tab == _KlipyTab.gifs) {
        final bounds = _tileAdBounds();
        final results = await _service.search(
          userId: widget.userId,
          query: query,
          adMinWidth: bounds.minW,
          adMaxWidth: bounds.maxW,
          adMinHeight: bounds.minH,
          adMaxHeight: bounds.maxH,
        );
        if (!mounted) return;
        setState(() {
          _gifItems = results;
          _loading = false;
        });
      } else {
        final results = await _service.searchStickers(
          userId: widget.userId,
          query: query,
        );
        if (!mounted) return;
        setState(() {
          _stickerItems = results;
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Search failed: $e';
      });
    }
  }

  Future<void> _openCutoutCreator() async {
    final created = await CutoutCreatorSheet.show(context);
    if (!mounted) return;
    await _loadLocalStickers();
    if (created != null && mounted) {
      Navigator.of(context).pop(
        KlipyPickerLocalStickerResult(pngBytes: created.pngBytes),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final height = MediaQuery.sizeOf(context).height * 0.66;

    return SafeArea(
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<_KlipyTab>(
                      segments: const [
                        ButtonSegment(
                          value: _KlipyTab.gifs,
                          label: Text('GIFs'),
                        ),
                        ButtonSegment(
                          value: _KlipyTab.stickers,
                          label: Text('Stickers'),
                        ),
                      ],
                      selected: {_tab},
                      onSelectionChanged: (s) => _switchTab(s.first),
                      showSelectedIcon: false,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Row(
                  children: [
                    Icon(Icons.search, size: 20, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        onChanged: _onQueryChanged,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Search KLIPY',
                          hintStyle: TextStyle(color: cs.onSurfaceVariant),
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          isDense: true,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                    if (_searchController.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          _searchController.clear();
                          _onQueryChanged('');
                          setState(() {});
                        },
                        icon: Icon(
                          Icons.close,
                          size: 18,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (_tab == _KlipyTab.stickers) ...[
                const SizedBox(height: 10),
                _buildMyStickersShelf(cs),
              ],
              const SizedBox(height: 10),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                        ? Center(
                            child: Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: cs.error),
                            ),
                          )
                        : _tab == _KlipyTab.gifs
                            ? _buildGifGrid(cs)
                            : _buildStickerGrid(cs),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMyStickersShelf(ColorScheme cs) {
    return SizedBox(
      height: 76,
      child: Row(
        children: [
          InkWell(
            onTap: _openCutoutCreator,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 84,
              height: 72,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: cs.primary.withValues(alpha: 0.4)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_circle_outline, size: 22, color: cs.primary),
                  const SizedBox(height: 4),
                  Text(
                    'Create Sticker',
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
                      height: 1.15,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _localStickers.isEmpty
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'My Stickers — tap Create Sticker to cut one out',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _localStickers.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final st = _localStickers[index];
                      return InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => Navigator.of(context).pop(
                          KlipyPickerLocalStickerResult(pngBytes: st.pngBytes),
                        ),
                        child: Container(
                          width: 72,
                          height: 72,
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest
                                .withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Image.memory(
                            st.pngBytes,
                            fit: BoxFit.contain,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildGifGrid(ColorScheme cs) {
    if (_gifItems.isEmpty) {
      return const Center(child: Text('No GIFs found'));
    }
    return GridView.builder(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.35,
      ),
      itemCount: _gifItems.length,
      itemBuilder: (context, index) {
        final item = _gifItems[index];
        if (item is KlipyAd) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: KlipyAdView(ad: item),
          );
        }
        final gif = item as KlipyGif;
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context).pop(
            KlipyPickerGifResult(
              gif: gif,
              query: _searchController.text.trim(),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.network(
              gif.previewUrl,
              fit: BoxFit.cover,
              loadingBuilder: (ctx, child, prog) => prog == null
                  ? child
                  : Container(color: cs.surfaceContainerHighest),
              errorBuilder: (_, __, ___) => Container(
                color: cs.surfaceContainerHighest,
                child: const Icon(Icons.broken_image),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStickerGrid(ColorScheme cs) {
    if (_stickerItems.isEmpty) {
      return const Center(child: Text('No stickers found'));
    }
    return GridView.builder(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.0,
      ),
      itemCount: _stickerItems.length,
      itemBuilder: (context, index) {
        final sticker = _stickerItems[index];
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context).pop(
            KlipyPickerGifResult(
              gif: sticker,
              query: _searchController.text.trim(),
            ),
          ),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Image.network(
              sticker.previewUrl,
              fit: BoxFit.contain,
              loadingBuilder: (ctx, child, prog) => prog == null
                  ? child
                  : const SizedBox.shrink(),
              errorBuilder: (_, __, ___) => const Icon(Icons.broken_image),
            ),
          ),
        );
      },
    );
  }
}
