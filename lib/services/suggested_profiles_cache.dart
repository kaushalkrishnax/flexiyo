import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

class SuggestedProfile {
  const SuggestedProfile({
    required this.id,
    required this.username,
    this.name,
    this.avatarUrl,
    this.mutualCount = 0,
  });

  final String id;
  final String username;
  final String? name;
  final String? avatarUrl;
  final int mutualCount;

  factory SuggestedProfile.fromJson(Map<String, dynamic> json) {
    return SuggestedProfile(
      id: (json['id'] as String?) ?? '',
      username: (json['username'] as String?) ?? 'user',
      name: json['name'] as String?,
      avatarUrl: json['avatar_url'] as String?,
      mutualCount: (json['mutual_count'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        if (name != null) 'name': name,
        if (avatarUrl != null) 'avatar_url': avatarUrl,
        'mutual_count': mutualCount,
      };
}

class SuggestedProfilesCache {
  SuggestedProfilesCache._();

  static final SuggestedProfilesCache instance = SuggestedProfilesCache._();
  static const int maxCached = 10;

  final Map<String, List<SuggestedProfile>> _mem = {};

  String _key(String ownerProfileId) =>
      'flexiyo_suggested_profiles_v1_$ownerProfileId';

  Future<List<SuggestedProfile>> getCached(String ownerProfileId) async {
    if (ownerProfileId.isEmpty) return const [];
    final cached = _mem[ownerProfileId];
    if (cached != null) return List.unmodifiable(cached);
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(ownerProfileId));
      if (raw == null || raw.isEmpty) return const [];
      final list = (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((e) => SuggestedProfile.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty)
          .take(maxCached)
          .toList();
      _mem[ownerProfileId] = list;
      return List.unmodifiable(list);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _save(String ownerProfileId, List<SuggestedProfile> list) async {
    final capped = list.take(maxCached).toList();
    _mem[ownerProfileId] = capped;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key(ownerProfileId),
        jsonEncode(capped.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> mergeFromServer(
    String ownerProfileId,
    List<SuggestedProfile> incoming,
  ) async {
    if (ownerProfileId.isEmpty || incoming.isEmpty) return;
    final existing = await getCached(ownerProfileId);
    final merged = <SuggestedProfile>[];
    final seen = <String>{};
    for (final p in incoming) {
      if (p.id.isNotEmpty && p.id != ownerProfileId && seen.add(p.id)) {
        merged.add(p);
      }
    }
    for (final p in existing) {
      if (merged.length >= maxCached) break;
      if (p.id.isNotEmpty && p.id != ownerProfileId && seen.add(p.id)) {
        merged.add(p);
      }
    }
    await _save(ownerProfileId, merged);
  }

  Future<List<SuggestedProfile>> pickUpToFive(
    String ownerProfileId,
    List<SuggestedProfile> primary, {
    required String excludeProfileId,
  }) async {
    final result = <SuggestedProfile>[];
    final seen = <String>{excludeProfileId, ownerProfileId};

    final primaryPool = primary.where((p) => !seen.contains(p.id)).toList();
    primaryPool.shuffle(math.Random());
    for (final p in primaryPool) {
      if (result.length >= 5) break;
      if (seen.add(p.id)) result.add(p);
    }

    if (result.length < 5) {
      final cached = (await getCached(ownerProfileId))
          .where((p) => !seen.contains(p.id))
          .toList();
      cached.shuffle(math.Random());
      for (final p in cached) {
        if (result.length >= 5) break;
        if (seen.add(p.id)) result.add(p);
      }
    }
    return result;
  }

  Future<void> removeFollowed(
    String ownerProfileId,
    String followedProfileId,
  ) async {
    if (ownerProfileId.isEmpty || followedProfileId.isEmpty) return;
    final existing = await getCached(ownerProfileId);
    final filtered =
        existing.where((p) => p.id != followedProfileId).toList();
    if (filtered.length != existing.length) {
      await _save(ownerProfileId, filtered);
    }
  }
}
