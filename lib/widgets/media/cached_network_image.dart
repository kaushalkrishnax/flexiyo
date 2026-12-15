import 'dart:typed_data';

import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/services/media/network_media_cache.dart';
import 'package:flexiyo/services/profile_media_cache.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:material_ui/material_ui.dart';

class CachedNetworkImageView extends StatefulWidget {
  const CachedNetworkImageView({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.ttl = NetworkMediaCache.defaultTtl,
    this.refreshOnManualReload = false,
    this.borderRadius,
    this.placeholder,
    this.errorWidget,
  });

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Duration ttl;
  final bool refreshOnManualReload;
  final BorderRadius? borderRadius;
  final Widget? placeholder;
  final Widget? errorWidget;

  @override
  State<CachedNetworkImageView> createState() => _CachedNetworkImageViewState();
}

class _CachedNetworkImageViewState extends State<CachedNetworkImageView> {
  Uint8List? _bytes;
  bool _failed = false;
  int _lastEpoch = 0;

  @override
  void initState() {
    super.initState();
    _lastEpoch = NetworkMediaCache.instance.refreshEpoch.value;
    if (widget.refreshOnManualReload) {
      NetworkMediaCache.instance.refreshEpoch.addListener(_onEpochChanged);
    }
    final mem = NetworkMediaCache.instance.getMemoryCached(_resolvedUrl);
    if (mem != null) {
      _bytes = mem;
    } else {
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant CachedNetworkImageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshOnManualReload != widget.refreshOnManualReload) {
      if (widget.refreshOnManualReload) {
        NetworkMediaCache.instance.refreshEpoch.addListener(_onEpochChanged);
      } else {
        NetworkMediaCache.instance.refreshEpoch.removeListener(_onEpochChanged);
      }
    }
    if (oldWidget.url != widget.url) {
      _failed = false;
      final mem = NetworkMediaCache.instance.getMemoryCached(_resolvedUrl);
      if (mem != null) {
        _bytes = mem;
      } else {
        _bytes = null;
        _load();
      }
    }
  }

  @override
  void dispose() {
    if (widget.refreshOnManualReload) {
      NetworkMediaCache.instance.refreshEpoch.removeListener(_onEpochChanged);
    }
    super.dispose();
  }

  void _onEpochChanged() {
    final current = NetworkMediaCache.instance.refreshEpoch.value;
    if (current != _lastEpoch) {
      _lastEpoch = current;
      _load(forceRefresh: true);
    }
  }

  String get _resolvedUrl {
    final raw = widget.url.trim();
    if (raw.startsWith('/')) {
      return '${AppConstants.apiBaseUrl}$raw';
    }
    return raw;
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final targetUrl = _resolvedUrl;
    var bytes = await NetworkMediaCache.instance.getOrFetch(
      targetUrl,
      ttl: widget.ttl,
      forceRefresh: forceRefresh,
    );
    if ((bytes == null || bytes.isEmpty) && mounted) {
      final file = await ProfileMediaCacheManager.resolveFile(targetUrl);
      if (file != null) {
        try {
          bytes = await file.readAsBytes();
        } catch (_) {}
      }
    }
    if (!mounted) return;
    setState(() {
      if (bytes != null && bytes.isNotEmpty) {
        _bytes = bytes;
        _failed = false;
      } else if (_bytes == null) {
        _failed = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_failed && _bytes == null) {
      return widget.errorWidget ??
          SizedBox(
            width: widget.width,
            height: widget.height,
          );
    }

    final bytes = _bytes;
    if (bytes == null) {
      if (widget.placeholder != null) return widget.placeholder!;
      if (widget.width != null && widget.height != null) {
        return SkeletonBox(
          width: widget.width!,
          height: widget.height!,
          borderRadius: widget.borderRadius ?? BorderRadius.zero,
        );
      }
      return const SizedBox.shrink();
    }

    final img = Image.memory(
      bytes,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) =>
          widget.errorWidget ??
          SizedBox(width: widget.width, height: widget.height),
    );

    if (widget.borderRadius != null) {
      return ClipRRect(borderRadius: widget.borderRadius!, child: img);
    }
    return img;
  }
}
