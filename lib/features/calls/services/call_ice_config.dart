import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/storage/secure_keys.dart';

// Isolated ICE config for voice and video calls using STUN plus Cloudflare Realtime TURN fallback.
// Direct P2P file sharing remains strictly STUN only in its own config file.
const List<String> kCallFallbackStunServers = <String>[
  'stun:stun.cloudflare.com:3478',
  'stun:stun.l.google.com:19302',
];

const int kCallRingTimeoutSeconds = 45;

Future<Map<String, dynamic>> buildCallIceConfig({
  SecureKeys? secureKeys,
}) async {
  final keys = secureKeys ?? SecureKeys.instance;
  try {
    final token = await keys.getJwt();
    if (token != null && token.isNotEmpty) {
      final dio = Dio(
        BaseOptions(
          baseUrl: AppConstants.apiBaseUrl,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          headers: <String, String>{
            'Authorization': 'Bearer $token',
          },
        ),
      );
      final response = await dio.post<Map<String, dynamic>>(
        '/api/calls/ice-servers',
      );
      final servers = response.data?['iceServers'];
      if (servers is List && servers.isNotEmpty) {
        return <String, dynamic>{
          'iceServers': servers
              .whereType<Map<dynamic, dynamic>>()
              .map((entry) => Map<String, dynamic>.from(entry))
              .toList(),
          'sdpSemantics': 'unified-plan',
          'iceCandidatePoolSize': 2,
        };
      }
    }
  } catch (_) {}

  return <String, dynamic>{
    'iceServers': <Map<String, dynamic>>[
      <String, dynamic>{'urls': kCallFallbackStunServers},
    ],
    'sdpSemantics': 'unified-plan',
    'iceCandidatePoolSize': 2,
  };
}
