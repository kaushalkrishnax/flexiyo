import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/models/calls/call_models.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter/foundation.dart';

abstract class CallTransport {
  CallTransportKind get kind;

  Future<bool> isAvailable();

  int maxVideoBitrateBps(int participantCount) {
    if (participantCount <= 2) return 700000;
    if (participantCount <= 4) return 550000;
    if (participantCount <= 6) return 400000;
    return 300000;
  }

  Future<void> dispose();
}

class P2pMeshCallTransport extends CallTransport {
  @override
  CallTransportKind get kind => CallTransportKind.p2p;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<void> dispose() async {}
}

// Secondary fallback transport for Cloudflare Realtime SFU with E2EE frame hooks.
class CloudflareSfuCallTransport extends CallTransport {
  CloudflareSfuCallTransport({SecureKeys? secureKeys})
      : _secureKeys = secureKeys ?? SecureKeys.instance;

  final SecureKeys _secureKeys;

  @override
  CallTransportKind get kind => CallTransportKind.sfu;

  @override
  Future<bool> isAvailable() async {
    try {
      final token = await _secureKeys.getJwt();
      if (token == null || token.isEmpty) return false;
      final dio = Dio(
        BaseOptions(
          baseUrl: AppConstants.apiBaseUrl,
          connectTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
          headers: <String, String>{'Authorization': 'Bearer $token'},
        ),
      );
      final res = await dio.post<Map<String, dynamic>>('/api/calls/sfu-token');
      return res.data?['enabled'] == true;
    } catch (err) {
      debugPrint('[Calls] SFU availability check failed: $err');
      return false;
    }
  }

  @override
  Future<void> dispose() async {}
}

// Tertiary fallback adapter kept as a stub to avoid native SDK bloat before closed testing.
class AgoraCallTransport extends CallTransport {
  AgoraCallTransport({SecureKeys? secureKeys})
      : _secureKeys = secureKeys ?? SecureKeys.instance;

  final SecureKeys _secureKeys;

  @override
  CallTransportKind get kind => CallTransportKind.agora;

  @override
  Future<bool> isAvailable() async {
    try {
      final token = await _secureKeys.getJwt();
      if (token == null || token.isEmpty) return false;
      final dio = Dio(
        BaseOptions(
          baseUrl: AppConstants.apiBaseUrl,
          connectTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
          headers: <String, String>{'Authorization': 'Bearer $token'},
        ),
      );
      final res =
          await dio.post<Map<String, dynamic>>('/api/calls/agora-token');
      return res.data?['enabled'] == true;
    } catch (err) {
      debugPrint('[Calls] Agora availability check failed: $err');
      return false;
    }
  }

  @override
  Future<void> dispose() async {}
}

class CallTransportSelector {
  CallTransportSelector({
    List<CallTransport>? transports,
  }) : _transports = transports ??
            <CallTransport>[
              P2pMeshCallTransport(),
              CloudflareSfuCallTransport(),
              AgoraCallTransport(),
            ];

  final List<CallTransport> _transports;

  Future<CallTransport> selectFallbackAfter(CallTransportKind failed) async {
    final startIdx = _transports.indexWhere((t) => t.kind == failed);
    for (var i = startIdx + 1; i < _transports.length; i++) {
      final candidate = _transports[i];
      if (await candidate.isAvailable()) return candidate;
    }
    return _transports.first;
  }

  CallTransport byKind(CallTransportKind kind) {
    return _transports.firstWhere(
      (t) => t.kind == kind,
      orElse: () => _transports.first,
    );
  }
}
