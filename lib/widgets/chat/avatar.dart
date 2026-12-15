import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/media/network_media_cache.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:material_ui/material_ui.dart';

class AvatarUrlResolver {
  AvatarUrlResolver._();

  static const Duration _ttl = Duration(minutes: 15);
  static final Map<String, ({String? url, DateTime fetchedAt})> _mem = {};
  static final Map<String, Future<String?>> _inFlight = {};
  static final ValueNotifier<int> version = ValueNotifier<int>(0);
  static int _lastEpoch = 0;

  static void _syncEpoch() {
    final current = NetworkMediaCache.instance.refreshEpoch.value;
    if (current != _lastEpoch) {
      _lastEpoch = current;
      _mem.clear();
    }
  }

  static bool _isFresh(({String? url, DateTime fetchedAt}) entry) =>
      DateTime.now().difference(entry.fetchedAt) < _ttl;

  static String? getCached(String username) {
    _syncEpoch();
    final entry = _mem[username.trim().toLowerCase()];
    if (entry == null || !_isFresh(entry)) return null;
    return entry.url;
  }

  static bool hasCachedEntry(String username) {
    _syncEpoch();
    final entry = _mem[username.trim().toLowerCase()];
    return entry != null && _isFresh(entry);
  }

  static void seed(String username, String? avatarUrl) {
    final key = username.trim().toLowerCase();
    if (key.isEmpty || key == 'unknown') return;
    _syncEpoch();
    final trimmed = avatarUrl?.trim();
    final normalized = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    final prev = _mem[key];
    if (normalized == null && prev?.url != null && _isFresh(prev!)) return;
    final changed = prev == null || prev.url != normalized;
    _mem[key] = (url: normalized, fetchedAt: DateTime.now());
    if (changed) version.value++;
  }

  static Future<String?> resolve(String username, {bool forceRefresh = false}) {
    final key = username.trim().toLowerCase();
    if (key.isEmpty || key == 'unknown') return Future.value(null);
    _syncEpoch();
    final cached = _mem[key];
    if (!forceRefresh && cached != null && _isFresh(cached)) {
      return Future.value(cached.url);
    }
    final existing = _inFlight[key];
    if (existing != null && !forceRefresh) return existing;

    final future = _fetch(key, forceRefresh: forceRefresh)
        .whenComplete(() => _inFlight.remove(key));
    _inFlight[key] = future;
    return future;
  }

  static Future<String?> _fetch(String key,
      {required bool forceRefresh}) async {
    if (!forceRefresh) {
      try {
        final row = await LocalDb.instance.getUserProfile(key);
        if (row != null) {
          final url = (row['avatar_url'] as String?)?.trim();
          final normalized = (url != null && url.isNotEmpty) ? url : null;
          seed(key, normalized);
          return normalized;
        }
      } catch (_) {}
    }

    try {
      final profile = await ApiService(SecureKeys.instance).getProfile(key);
      await LocalDb.instance.upsertUserProfile(profile.toDbRow());
      final url = profile.avatarUrl?.trim();
      final normalized = (url != null && url.isNotEmpty) ? url : null;
      seed(key, normalized);
      return normalized;
    } catch (_) {
      return _mem[key]?.url;
    }
  }
}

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
  String? _resolvedUrl;
  int _lastEpoch = 0;

  @override
  void initState() {
    super.initState();
    _lastEpoch = NetworkMediaCache.instance.refreshEpoch.value;
    NetworkMediaCache.instance.refreshEpoch.addListener(_onEpochChanged);
    AvatarUrlResolver.version.addListener(_onResolverUpdated);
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
    AvatarUrlResolver.version.removeListener(_onResolverUpdated);
    super.dispose();
  }

  void _onResolverUpdated() {
    final explicit = widget.avatarUrl?.trim();
    if (explicit != null && explicit.isNotEmpty) return;
    final cached = AvatarUrlResolver.getCached(widget.username);
    if (mounted && cached != null && cached != _resolvedUrl) {
      setState(() => _resolvedUrl = cached);
    }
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
      AvatarUrlResolver.seed(widget.username, explicit);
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

  Widget _buildDefaultAvatar() {
    final size = widget.radius * 2;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final assetPath = isDark
        ? 'assets/images/default_profile_avatar_dark.png'
        : 'assets/images/default_profile_avatar_light.png';
    return ClipOval(
      child: Image.asset(
        assetPath,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => CircleAvatar(
          radius: widget.radius,
          backgroundColor:
              isDark ? const Color(0xFF2B2D31) : const Color(0xFFE5E7EB),
          child: Icon(
            Icons.person_rounded,
            color: isDark ? Colors.white54 : Colors.black45,
            size: widget.radius * 1.05,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = _resolvedUrl;
    if (url == null || url.isEmpty) {
      return _buildDefaultAvatar();
    }
    return CachedAvatar(
      url: url,
      size: widget.radius * 2,
      fallbackText: widget.username,
    );
  }
}
