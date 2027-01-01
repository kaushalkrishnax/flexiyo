import 'dart:math';

import 'package:flexiyo/services/music/itunes_music_service.dart';
import 'package:material_ui/material_ui.dart';

const String kNoteDefaultColorHex = '#26282E';
const Color kNoteSheetBackground = Color(0xFF14161B);
const double kNoteAvatarRadius = 42;
const double kNoteBubbleMaxWidth = 92;

const List<String> kNoteEmptyPlaceholders = [
  'Obsessed with\na song?',
  'Drop a\nthought...',
  'Current vibe?',
  'What is on\nreplay?',
  'Share a\nmoment...',
  'Say something\nreal...',
  'Mood right\nnow?',
];

const List<String> kNoteSongPlaceholders = [
  'Say something\nabout it...',
  'Why this\ntrack?',
  'Rate this\nsong...',
];

String pickRandomNotePlaceholder({bool hasSong = false}) {
  final pool = hasSong ? kNoteSongPlaceholders : kNoteEmptyPlaceholders;
  return pool[Random().nextInt(pool.length)];
}

enum NoteAudience {
  friends('friends', 'friends'),
  closeFriends('close_friends', 'close friends');

  const NoteAudience(this.apiValue, this.label);
  final String apiValue;
  final String label;

  static NoteAudience fromApi(String? raw) {
    return raw == 'close_friends'
        ? NoteAudience.closeFriends
        : NoteAudience.friends;
  }
}

Color resolveNoteColor(String? raw, {required bool isDark}) {
  if (raw == null || raw.isEmpty) {
    return isDark ? const Color(0xFF26282E) : const Color(0xFFF0F2F5);
  }
  final cleaned = raw.replaceFirst('#', '');
  if (cleaned.length == 6 || cleaned.length == 8) {
    final value =
        int.tryParse(cleaned.length == 6 ? 'FF$cleaned' : cleaned, radix: 16);
    if (value != null) return Color(value);
  }
  return isDark ? const Color(0xFF26282E) : const Color(0xFFF0F2F5);
}

Color resolveNoteTextColor(Color bg) {
  return bg.computeLuminance() > 0.55 ? Colors.black : Colors.white;
}

String formatRelativeNoteTime(int createdAtMs) {
  final diffMs = DateTime.now().millisecondsSinceEpoch - createdAtMs;
  if (diffMs < 60000) return 'now';
  final mins = diffMs ~/ 60000;
  if (mins < 60) return '${mins}m';
  final hours = mins ~/ 60;
  if (hours < 24) return '${hours}h';
  return '${hours ~/ 24}d';
}

MusicTrackRef? _parseNoteMusic(dynamic raw) {
  if (raw is! Map<String, dynamic>) return null;
  return MusicTrackRef.tryParseJsonMap({
    ...raw,
    'cover_url': raw['artworkUrl'] ?? raw['coverUrl'] ?? raw['cover_url'] ?? '',
  });
}

class NoteItem {
  const NoteItem({
    required this.id,
    required this.userId,
    required this.username,
    this.name,
    this.avatarUrl,
    this.audience = NoteAudience.friends,
    this.text,
    this.color,
    this.music,
    required this.createdAt,
    required this.expiresAt,
    this.likeCount,
    this.likedByMe = false,
    this.recentLikers = const [],
  });

  final String id;
  final String userId;
  final String username;
  final String? name;
  final String? avatarUrl;
  final NoteAudience audience;
  final String? text;
  final String? color;
  final MusicTrackRef? music;
  final int createdAt;
  final int expiresAt;
  final int? likeCount;
  final bool likedByMe;
  final List<NoteLiker> recentLikers;

  bool get isExpired => DateTime.now().millisecondsSinceEpoch >= expiresAt;

  String get displayName {
    final trimmed = name?.trim() ?? '';
    return trimmed.isNotEmpty ? trimmed : username;
  }

  NoteItem copyWith({
    int? likeCount,
    bool? likedByMe,
    List<NoteLiker>? recentLikers,
  }) {
    return NoteItem(
      id: id,
      userId: userId,
      username: username,
      name: name,
      avatarUrl: avatarUrl,
      audience: audience,
      text: text,
      color: color,
      music: music,
      createdAt: createdAt,
      expiresAt: expiresAt,
      likeCount: likeCount ?? this.likeCount,
      likedByMe: likedByMe ?? this.likedByMe,
      recentLikers: recentLikers ?? this.recentLikers,
    );
  }

  factory NoteItem.fromJson(Map<String, dynamic> json) {
    final rawLikers = json['recentLikers'];
    final recentLikers = rawLikers is List
        ? rawLikers
            .whereType<Map<String, dynamic>>()
            .map(NoteLiker.fromJson)
            .toList()
        : const <NoteLiker>[];
    return NoteItem(
      id: json['id']?.toString() ?? '',
      userId: json['userId']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      name: (json['name'] ?? json['displayName'])?.toString(),
      avatarUrl: json['avatarUrl']?.toString(),
      audience: NoteAudience.fromApi(json['audience']?.toString()),
      text: json['text']?.toString(),
      color: json['color']?.toString(),
      music: _parseNoteMusic(json['music']),
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      expiresAt: (json['expiresAt'] as num?)?.toInt() ?? 0,
      likeCount: (json['likeCount'] as num?)?.toInt(),
      likedByMe: json['likedByMe'] == true,
      recentLikers: recentLikers,
    );
  }
}

class NotePreview {
  const NotePreview({
    required this.id,
    required this.userId,
    this.text,
    this.color,
    this.music,
    required this.createdAt,
    required this.expiresAt,
  });

  final String id;
  final String userId;
  final String? text;
  final String? color;
  final MusicTrackRef? music;
  final int createdAt;
  final int expiresAt;

  bool get isExpired => DateTime.now().millisecondsSinceEpoch >= expiresAt;

  factory NotePreview.fromJson(Map<String, dynamic> json) {
    return NotePreview(
      id: json['id']?.toString() ?? '',
      userId: json['userId']?.toString() ?? '',
      text: json['text']?.toString(),
      color: json['color']?.toString(),
      music: _parseNoteMusic(json['music']),
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      expiresAt: (json['expiresAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class NoteLiker {
  const NoteLiker({
    required this.userId,
    required this.username,
    this.name,
    this.avatarUrl,
    required this.likedAt,
  });

  final String userId;
  final String username;
  final String? name;
  final String? avatarUrl;
  final int likedAt;

  String get displayName {
    final trimmed = name?.trim() ?? '';
    return trimmed.isNotEmpty ? trimmed : username;
  }

  factory NoteLiker.fromJson(Map<String, dynamic> json) {
    return NoteLiker(
      userId: json['userId']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      name: json['name']?.toString(),
      avatarUrl: json['avatarUrl']?.toString(),
      likedAt: (json['likedAt'] as num?)?.toInt() ?? 0,
    );
  }
}
