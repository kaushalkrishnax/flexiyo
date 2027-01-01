import 'dart:convert';

import 'package:flexiyo/models/note.dart';
import 'package:flexiyo/services/music/itunes_music_service.dart';

const String kPrivateFeedReplyPrefix = 'FY_PVT_FEED_REPLY:';

class PrivateFeedReplyPayload {
  const PrivateFeedReplyPayload({
    this.version = 2,
    required this.type,
    required this.contentId,
    required this.createdAt,
    required this.expiresAt,
    required this.replyText,
    this.noteText,
    this.noteColor,
    this.noteMusic,
    this.noteAuthorId,
    this.noteAuthorUsername,
    this.noteAuthorName,
    this.noteAuthorAvatarUrl,
    this.noteAudience,
  });

  final int version;
  final String type;
  final String contentId;
  final int createdAt;
  final int expiresAt;
  final String replyText;
  final String? noteText;
  final String? noteColor;
  final Map<String, dynamic>? noteMusic;
  final String? noteAuthorId;
  final String? noteAuthorUsername;
  final String? noteAuthorName;
  final String? noteAuthorAvatarUrl;
  final String? noteAudience;

  bool get isNote => type == 'note';
  bool get isFlick => type == 'flick';
  bool get isExpired => DateTime.now().millisecondsSinceEpoch > expiresAt;

  MusicTrackRef? get parsedNoteMusic =>
      noteMusic != null ? MusicTrackRef.tryParseJsonMap(noteMusic!) : null;

  bool get hasNoteMetadata =>
      (noteText != null && noteText!.trim().isNotEmpty) ||
      parsedNoteMusic != null ||
      noteColor != null;

  NoteItem toNoteItem() {
    return NoteItem(
      id: contentId,
      userId: noteAuthorId ?? '',
      username: noteAuthorUsername ?? '',
      name: noteAuthorName,
      avatarUrl: noteAuthorAvatarUrl,
      audience: NoteAudience.fromApi(noteAudience),
      text: noteText,
      color: noteColor,
      music: parsedNoteMusic,
      createdAt: createdAt,
      expiresAt: expiresAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'v': version,
        'type': type,
        'contentId': contentId,
        'createdAt': createdAt,
        'expiresAt': expiresAt,
        'replyText': replyText,
        if (noteText != null) 'noteText': noteText,
        if (noteColor != null) 'noteColor': noteColor,
        if (noteMusic != null) 'noteMusic': noteMusic,
        if (noteAuthorId != null) 'noteAuthorId': noteAuthorId,
        if (noteAuthorUsername != null)
          'noteAuthorUsername': noteAuthorUsername,
        if (noteAuthorName != null) 'noteAuthorName': noteAuthorName,
        if (noteAuthorAvatarUrl != null)
          'noteAuthorAvatarUrl': noteAuthorAvatarUrl,
        if (noteAudience != null) 'noteAudience': noteAudience,
      };

  String encode() => '$kPrivateFeedReplyPrefix${jsonEncode(toJson())}';

  static PrivateFeedReplyPayload? tryParse(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (!trimmed.startsWith(kPrivateFeedReplyPrefix)) return null;
    try {
      final jsonPart = trimmed.substring(kPrivateFeedReplyPrefix.length);
      final decoded = jsonDecode(jsonPart);
      if (decoded is! Map<String, dynamic>) return null;
      final type = decoded['type']?.toString() ?? '';
      final contentId = decoded['contentId']?.toString() ?? '';
      final createdAt = (decoded['createdAt'] as num?)?.toInt() ?? 0;
      final expiresAt = (decoded['expiresAt'] as num?)?.toInt() ?? 0;
      final replyText = decoded['replyText']?.toString() ?? '';
      if (type.isEmpty || contentId.isEmpty) return null;
      final rawMusic = decoded['noteMusic'];
      return PrivateFeedReplyPayload(
        version: (decoded['v'] as num?)?.toInt() ?? 1,
        type: type,
        contentId: contentId,
        createdAt: createdAt,
        expiresAt: expiresAt,
        replyText: replyText,
        noteText: decoded['noteText']?.toString(),
        noteColor: decoded['noteColor']?.toString(),
        noteMusic: rawMusic is Map<String, dynamic> ? rawMusic : null,
        noteAuthorId: decoded['noteAuthorId']?.toString(),
        noteAuthorUsername: decoded['noteAuthorUsername']?.toString(),
        noteAuthorName: decoded['noteAuthorName']?.toString(),
        noteAuthorAvatarUrl: decoded['noteAuthorAvatarUrl']?.toString(),
        noteAudience: decoded['noteAudience']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }
}
