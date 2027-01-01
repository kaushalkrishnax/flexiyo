import 'dart:convert';

class MessageContent {
  const MessageContent({
    required this.ciphertext,
    required this.nonce,
    required this.authTag,
    required this.keyEpoch,
  });

  final String ciphertext;
  final String nonce;
  final String authTag;
  final int keyEpoch;

  static String serialize({
    required String ciphertext,
    required String nonce,
    required String authTag,
    required int keyEpoch,
  }) {
    return jsonEncode({
      'c': ciphertext,
      'n': nonce,
      't': authTag,
      'k': keyEpoch,
    });
  }

  static MessageContent? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map) return null;
      final ciphertext = value['c'];
      final nonce = value['n'];
      final authTag = value['t'];
      final keyEpoch = value['k'];
      if (ciphertext is String &&
          nonce is String &&
          authTag is String &&
          keyEpoch is num) {
        return MessageContent(
          ciphertext: ciphertext,
          nonce: nonce,
          authTag: authTag,
          keyEpoch: keyEpoch.toInt(),
        );
      }
    } catch (_) {}
    return null;
  }
}
