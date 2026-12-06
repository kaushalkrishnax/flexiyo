import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/media/network_media_cache.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/media/cached_network_image.dart';
import 'package:flutter/material.dart';

/// Resolves and caches avatar URLs by username via LocalDb and ApiService.
class AvatarUrlResolver {
  AvatarUrlResolver._();

  static final Map<String, String?> _mem = {};
  static final Map<String, Future<String?>> _inFlight = {};
  static int _lastEpoch = 0;

  static void _syncEpoch() {
    final current = NetworkMediaCache.instance.refreshEpoch.value;
    if (current != _lastEpoch) {
      _lastEpoch = current;
      _mem.clear();
    }
  }

  static String? getCached(String username) {
    _syncEpoch();
    return _mem[username.toLowerCase()];
  }

  static bool hasCachedEntry(String username) {
    _syncEpoch();
    return _mem.containsKey(username.toLowerCase());
  }

  static void seed(String username, String? avatarUrl) {
    final key = username.trim().toLowerCase();
    if (key.isEmpty || key == 'unknown') return;
    _syncEpoch();
    final trimmed = avatarUrl?.trim();
    _mem[key] = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  static Future<String?> resolve(String username, {bool forceRefresh = false}) {
    final key = username.trim().toLowerCase();
    if (key.isEmpty || key == 'unknown') return Future.value(null);
    _syncEpoch();
    if (!forceRefresh && _mem.containsKey(key)) {
      return Future.value(_mem[key]);
    }
    final existing = _inFlight[key];
    if (existing != null && !forceRefresh) return existing;

    final future = _fetch(key, forceRefresh: forceRefresh)
        .whenComplete(() => _inFlight.remove(key));
    _inFlight[key] = future;
    return future;
  }

  static Future<String?> _fetch(String key, {required bool forceRefresh}) async {
    if (!forceRefresh) {
      try {
        final row = await LocalDb.instance.getUserProfile(key);
        if (row != null) {
          final url = (row['avatar_url'] as String?)?.trim();
          final normalized = (url != null && url.isNotEmpty) ? url : null;
          _mem[key] = normalized;
          return normalized;
        }
      } catch (_) {}
    }

    try {
      final profile = await ApiService(SecureKeys.instance).getProfile(key);
      await LocalDb.instance.upsertUserProfile(profile.toDbRow());
      final url = profile.avatarUrl?.trim();
      final normalized = (url != null && url.isNotEmpty) ? url : null;
      _mem[key] = normalized;
      return normalized;
    } catch (_) {
      return _mem[key];
    }
  }
}

/// Circular user avatar that shows the user's avatar image when available,
/// falling back to the first letter of [username] over a deterministic color.
class UserAvatar extends StatefulWidget {
  const UserAvatar({
    super.key,
    required this.username,
    this.radius = 24,
    this.avatarUrl,
  });

  final String username;
  final double radius;
  final String? avatarUrl;

  @override
  State<UserAvatar> createState() => _UserAvatarState();
}

class _UserAvatarState extends State<UserAvatar> {
  static const _palette = [
    Color(0xFF5C6BC0),
    Color(0xFF42A5F5),
    Color(0xFF26C6DA),
    Color(0xFF26A69A),
    Color(0xFF66BB6A),
    Color(0xFFD4E157),
    Color(0xFFFFCA28),
    Color(0xFFFFA726),
    Color(0xFFEF5350),
    Color(0xFFEC407A),
    Color(0xFFAB47BC),
    Color(0xFF7E57C2),
  ];

  String? _resolvedUrl;
  int _lastEpoch = 0;

  @override
  void initState() {
    super.initState();
    _lastEpoch = NetworkMediaCache.instance.refreshEpoch.value;
    NetworkMediaCache.instance.refreshEpoch.addListener(_onEpochChanged);
    _initUrl();
  }

  @override
  void didUpdateWidget(covariant UserAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.username != widget.username ||
        oldWidget.avatarUrl != widget.avatarUrl) {
      _initUrl();
    }
  }

  @override
  void dispose() {
    NetworkMediaCache.instance.refreshEpoch.removeListener(_onEpochChanged);
    super.dispose();
  }

  void _onEpochChanged() {
    final current = NetworkMediaCache.instance.refreshEpoch.value;
    if (current != _lastEpoch) {
      _lastEpoch = current;
      _loadUrl(forceRefresh: true);
    }
  }

  void _initUrl() {
    final explicit = widget.avatarUrl?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      _resolvedUrl = explicit;
      return;
    }
    if (AvatarUrlResolver.hasCachedEntry(widget.username)) {
      _resolvedUrl = AvatarUrlResolver.getCached(widget.username);
      return;
    }
    _resolvedUrl = null;
    _loadUrl();
  }

  Future<void> _loadUrl({bool forceRefresh = false}) async {
    final explicit = widget.avatarUrl?.trim();
    if (!forceRefresh && explicit != null && explicit.isNotEmpty) return;
    final url = await AvatarUrlResolver.resolve(
      widget.username,
      forceRefresh: forceRefresh,
    );
    if (!mounted) return;
    if (url != _resolvedUrl) {
      setState(() => _resolvedUrl = url);
    }
  }

  Color _colorFor(String name) {
    final hash = name.isEmpty ? 0 : name.codeUnits.fold(0, (h, c) => h ^ c);
    return _palette[hash.abs() % _palette.length];
  }

  Widget _buildInitialsFallback() {
    final initial =
        widget.username.isNotEmpty ? widget.username[0].toUpperCase() : '?';
    return CircleAvatar(
      radius: widget.radius,
      backgroundColor: _colorFor(widget.username),
      child: Text(
        initial,
        style: TextStyle(
          color: Colors.white,
          fontSize: widget.radius * 0.75,
          fontWeight: FontWeight.w600,
          height: 1,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = _resolvedUrl;
    if (url == null || url.isEmpty) {
      return _buildInitialsFallback();
    }
    final fallback = _buildInitialsFallback();
    return ClipOval(
      child: SizedBox(
        width: widget.radius * 2,
        height: widget.radius * 2,
        child: CachedNetworkImageView(
          url: url,
          width: widget.radius * 2,
          height: widget.radius * 2,
          fit: BoxFit.cover,
          ttl: NetworkMediaCache.profileTtl,
          refreshOnManualReload: true,
          placeholder: fallback,
          errorWidget: fallback,
        ),
      ),
    );
  }
}
