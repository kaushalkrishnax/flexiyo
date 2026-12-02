import 'dart:async';

import 'package:flexiyo/services/klipy_service.dart';
import 'package:flexiyo/widgets/media/klipy_ad_view.dart';
import 'package:flutter/material.dart';

class KlipyGifPickerSheet extends StatefulWidget {
  const KlipyGifPickerSheet({
    super.key,
    required this.userId,
    this.service,
  });

  final String userId;
  final KlipyService? service;

  static Future<({KlipyGif gif, String query})?> show(
    BuildContext context, {
    required String userId,
    KlipyService? service,
  }) {
    return showModalBottomSheet<({KlipyGif gif, String query})>(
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
  List<KlipyGridItem> _items = const [];
  bool _loading = true;
  String? _error;

  ({int minW, int maxW, int minH, int maxH}) _tileAdBounds() {
    final screenW =
        mounted ? MediaQuery.sizeOf(context).width : 400.0;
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadTrending();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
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
        _items = results;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load GIFs: $e';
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
        _items = results;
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final height = MediaQuery.sizeOf(context).height * 0.62;

    return SafeArea(
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            children: [
              Container(
                height: 50,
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
                              const EdgeInsets.symmetric(vertical: 14),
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
              const SizedBox(height: 12),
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
                        : _items.isEmpty
                            ? const Center(child: Text('No GIFs found'))
                            : GridView.builder(
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  mainAxisSpacing: 8,
                                  crossAxisSpacing: 8,
                                  childAspectRatio: 1.35,
                                ),
                                itemCount: _items.length,
                                itemBuilder: (context, index) {
                                  final item = _items[index];
                                  if (item is KlipyAd) {
                                    return ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: KlipyAdView(ad: item),
                                    );
                                  }
                                  final gif = item as KlipyGif;
                                  return InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => Navigator.of(context).pop((
                                      gif: gif,
                                      query: _searchController.text.trim(),
                                    )),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: Image.network(
                                        gif.previewUrl,
                                        fit: BoxFit.cover,
                                        loadingBuilder: (ctx, child, prog) =>
                                            prog == null
                                                ? child
                                                : Container(
                                                    color: cs
                                                        .surfaceContainerHighest,
                                                  ),
                                        errorBuilder: (_, __, ___) => Container(
                                          color: cs.surfaceContainerHighest,
                                          child: const Icon(Icons.broken_image),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
