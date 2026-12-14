import 'dart:io';

import 'package:flexiyo/services/profile_media_cache.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class CachedAvatar extends StatefulWidget {
  const CachedAvatar({
    super.key,
    required this.url,
    required this.size,
    this.fallbackText = '',
    this.backgroundColor,
    this.foregroundColor,
    this.border,
  });

  final String? url;
  final double size;
  final String fallbackText;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final BoxBorder? border;

  @override
  State<CachedAvatar> createState() => _CachedAvatarState();
}

class _CachedAvatarState extends State<CachedAvatar> {
  File? _file;
  bool _failed = false;
  bool _fromNetwork = false;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _syncOrLoad();
  }

  @override
  void didUpdateWidget(covariant CachedAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _syncOrLoad();
    }
  }

  void _syncOrLoad() {
    final url = widget.url;
    _loadToken++;
    final token = _loadToken;

    if (url == null || url.isEmpty || kIsWeb) {
      _file = null;
      _failed = false;
      _fromNetwork = false;
      return;
    }

    final memFile = ProfileMediaCacheManager.getCachedFileSync(url);
    if (memFile != null) {
      _file = memFile;
      _failed = false;
      _fromNetwork = false;
      return;
    }

    _file = null;
    _failed = false;
    _fromNetwork = false;

    _loadAsync(url, token);
  }

  Future<void> _loadAsync(String url, int token) async {
    final alreadyOnDisk = await ProfileMediaCacheManager.isInDiskCache(url);
    final file = await ProfileMediaCacheManager.resolveFile(url);
    if (!mounted || token != _loadToken) return;
    setState(() {
      if (file != null) {
        _file = file;
        _failed = false;
        _fromNetwork = !alreadyOnDisk;
      } else {
        _file = null;
        _failed = true;
      }
    });
  }

  String _initialLetter() {
    final trimmed = widget.fallbackText.trim();
    if (trimmed.isEmpty) return '?';
    return trimmed[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = widget.backgroundColor ?? cs.primaryContainer;
    final fg = widget.foregroundColor ?? cs.onPrimaryContainer;
    final url = widget.url;
    final hasUrl = url != null && url.isNotEmpty;

    Widget content;
    if (!hasUrl || _failed) {
      content = Center(
        child: Text(
          _initialLetter(),
          style: TextStyle(
            color: fg,
            fontSize: (widget.size * 0.42).clamp(10.0, 36.0),
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    } else if (kIsWeb) {
      content = Image.network(
        url,
        width: widget.size,
        height: widget.size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Center(
          child: Text(
            _initialLetter(),
            style: TextStyle(
              color: fg,
              fontSize: (widget.size * 0.42).clamp(10.0, 36.0),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    } else if (_file != null) {
      final image = Image.file(
        _file!,
        key: ValueKey(url),
        width: widget.size,
        height: widget.size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => Center(
          child: Text(
            _initialLetter(),
            style: TextStyle(
              color: fg,
              fontSize: (widget.size * 0.42).clamp(10.0, 36.0),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
      if (_fromNetwork) {
        content = TweenAnimationBuilder<double>(
          key: ValueKey('fade_$url'),
          tween: Tween(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: 220),
          builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
          child: image,
        );
      } else {
        content = image;
      }
    } else {
      content = const SizedBox.shrink();
    }

    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: bg,
        border: widget.border,
      ),
      child: ClipOval(child: content),
    );
  }
}

class CachedBanner extends StatefulWidget {
  const CachedBanner({
    super.key,
    required this.url,
    this.height,
    this.width,
    this.fit = BoxFit.cover,
    this.placeholder,
    this.borderRadius,
  });

  final String? url;
  final double? height;
  final double? width;
  final BoxFit fit;
  final Widget? placeholder;
  final BorderRadius? borderRadius;

  @override
  State<CachedBanner> createState() => _CachedBannerState();
}

class _CachedBannerState extends State<CachedBanner> {
  File? _file;
  bool _failed = false;
  bool _fromNetwork = false;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _syncOrLoad();
  }

  @override
  void didUpdateWidget(covariant CachedBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _syncOrLoad();
    }
  }

  void _syncOrLoad() {
    final url = widget.url;
    _loadToken++;
    final token = _loadToken;

    if (url == null || url.isEmpty || kIsWeb) {
      _file = null;
      _failed = false;
      _fromNetwork = false;
      return;
    }

    final memFile = ProfileMediaCacheManager.getCachedFileSync(url);
    if (memFile != null) {
      _file = memFile;
      _failed = false;
      _fromNetwork = false;
      return;
    }

    _file = null;
    _failed = false;
    _fromNetwork = false;

    _loadAsync(url, token);
  }

  Future<void> _loadAsync(String url, int token) async {
    final alreadyOnDisk = await ProfileMediaCacheManager.isInDiskCache(url);
    final file = await ProfileMediaCacheManager.resolveFile(url);
    if (!mounted || token != _loadToken) return;
    setState(() {
      if (file != null) {
        _file = file;
        _failed = false;
        _fromNetwork = !alreadyOnDisk;
      } else {
        _file = null;
        _failed = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.url;
    final hasUrl = url != null && url.isNotEmpty;
    final fallback = widget.placeholder ?? const SizedBox.shrink();

    Widget content;
    if (!hasUrl || _failed) {
      content = fallback;
    } else if (kIsWeb) {
      content = Image.network(
        url,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        errorBuilder: (_, __, ___) => fallback,
      );
    } else if (_file != null) {
      final image = Image.file(
        _file!,
        key: ValueKey(url),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => fallback,
      );
      if (_fromNetwork) {
        content = TweenAnimationBuilder<double>(
          key: ValueKey('fade_$url'),
          tween: Tween(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: 220),
          builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
          child: image,
        );
      } else {
        content = image;
      }
    } else {
      content = SizedBox(width: widget.width, height: widget.height);
    }

    if (widget.borderRadius != null) {
      return ClipRRect(borderRadius: widget.borderRadius!, child: content);
    }
    return content;
  }
}
