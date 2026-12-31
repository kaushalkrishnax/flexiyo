import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class IncomingSharePayload {
  const IncomingSharePayload({
    this.text,
    this.uris = const [],
  });

  final String? text;
  final List<String> uris;

  bool get isEmpty => (text == null || text!.isEmpty) && uris.isEmpty;

  static IncomingSharePayload? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    final text = raw['text'] as String?;
    final rawUris = raw['uris'];
    final uris = rawUris is List
        ? rawUris.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final payload = IncomingSharePayload(text: text, uris: uris);
    return payload.isEmpty ? null : payload;
  }
}

class OsShareService {
  OsShareService._();

  static const MethodChannel _channel =
      MethodChannel('com.flexiyo.flexiyo/share_intent');
  static void Function(IncomingSharePayload payload)? onShareReceived;

  static void attach() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShareIntent') {
        final payload = IncomingSharePayload.fromMap(call.arguments);
        if (payload != null) {
          onShareReceived?.call(payload);
        }
      }
    });
  }

  static Future<IncomingSharePayload?> getInitialShare() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>('getInitialShare');
      return IncomingSharePayload.fromMap(raw);
    } catch (_) {
      return null;
    }
  }
}
