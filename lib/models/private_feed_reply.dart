import 'dart:convert';

const String kPrivateFeedReplyPrefix = 'FY_PVT_FEED_REPLY:';

class PrivateFeedReplyPayload {
  const PrivateFeedReplyPayload({
    this.version = 1,
    required this.type,
    required this.contentId,
    required this.createdAt,
    required this.expiresAt,
    required this.replyText,
  });

  final int version;
  final String type;
  final String contentId;
  final int createdAt;
  final int expiresAt;
  final String replyText;

  bool get isNote => type == 'note';
  bool get isFlick => type == 'flick';
  bool get isExpired => DateTime.now().millisecondsSinceEpoch > expiresAt;

  Map<String, dynamic> toJson() => {
        'v': version,
        'type': type,
        'contentId': contentId,
        'createdAt': createdAt,
        'expiresAt': expiresAt,
        'replyText': replyText,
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
      return PrivateFeedReplyPayload(
        version: (decoded['v'] as num?)?.toInt() ?? 1,
        type: type,
        contentId: contentId,
        createdAt: createdAt,
        expiresAt: expiresAt,
        replyText: replyText,
      );
    } catch (_) {
      return null;
    }
  }
}
