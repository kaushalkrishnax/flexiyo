import 'package:flexiyo/features/p2p_transfer/models/p2p_transfer_models.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

class P2pIceDiagnosticsParser {
  static P2pIceDiagnostics parseFromSdp(
    String sdp, {
    int gatheringDurationMs = 0,
    String iceState = 'new',
    String peerState = 'new',
  }) {
    final lines = sdp.split(RegExp(r'\r?\n'));
    final candidateLines = <String>[];
    var hostCount = 0;
    var srflxCount = 0;
    var prflxCount = 0;
    var relayCount = 0;
    var ipv4Count = 0;
    var ipv6Count = 0;

    for (final raw in lines) {
      final line = raw.trim();
      if (!line.startsWith('a=candidate:')) continue;
      candidateLines.add(line);
      final parts = line.substring('a=candidate:'.length).split(RegExp(r'\s+'));
      if (parts.length < 8) continue;
      final address = parts[4];
      final typIndex = parts.indexOf('typ');
      final candidateType = (typIndex != -1 && typIndex + 1 < parts.length)
          ? parts[typIndex + 1]
          : '';

      switch (candidateType) {
        case 'host':
          hostCount++;
          break;
        case 'srflx':
          srflxCount++;
          break;
        case 'prflx':
          prflxCount++;
          break;
        case 'relay':
          relayCount++;
          break;
      }

      if (isIpv6Address(address)) {
        ipv6Count++;
      } else if (isIpv4Address(address)) {
        ipv4Count++;
      }
    }

    return P2pIceDiagnostics(
      hostCount: hostCount,
      srflxCount: srflxCount,
      prflxCount: prflxCount,
      relayCount: relayCount,
      ipv4Count: ipv4Count,
      ipv6Count: ipv6Count,
      gatheringDurationMs: gatheringDurationMs,
      iceState: iceState,
      peerState: peerState,
      candidates: candidateLines,
    );
  }

  static bool isIpv4Address(String address) {
    final octets = address.split('.');
    if (octets.length != 4) return false;
    for (final octet in octets) {
      final value = int.tryParse(octet);
      if (value == null || value < 0 || value > 255) return false;
    }
    return true;
  }

  static bool isIpv6Address(String address) {
    return address.contains(':') && !address.contains('.local');
  }

  static Future<P2pSelectedPairStats?> inspectSelectedPair(
    RTCPeerConnection pc,
  ) async {
    try {
      final reports = await pc.getStats();
      final byId = <String, Map<String, dynamic>>{};
      for (final report in reports) {
        byId[report.id] = Map<String, dynamic>.from(report.values);
      }

      for (final values in byId.values) {
        final type = values['type'];
        final state = values['state'];
        final nominated = values['nominated'] == true;
        if (type == 'candidate-pair' && (nominated || state == 'succeeded')) {
          final local = byId[values['localCandidateId']?.toString()];
          final remote = byId[values['remoteCandidateId']?.toString()];
          final localAddr =
              (local?['address'] ?? local?['ip'] ?? '').toString();
          final remoteAddr =
              (remote?['address'] ?? remote?['ip'] ?? '').toString();
          final family = (isIpv6Address(localAddr) || isIpv6Address(remoteAddr))
              ? 'IPv6'
              : 'IPv4';
          return P2pSelectedPairStats(
            localType: (local?['candidateType'] ?? 'unknown').toString(),
            remoteType: (remote?['candidateType'] ?? 'unknown').toString(),
            protocol: (local?['protocol'] ?? 'udp').toString(),
            addressFamily: family,
          );
        }
      }
    } catch (_) {}
    return null;
  }
}

class P2pSelectedPairStats {
  const P2pSelectedPairStats({
    required this.localType,
    required this.remoteType,
    required this.protocol,
    required this.addressFamily,
  });

  final String localType;
  final String remoteType;
  final String protocol;
  final String addressFamily;
}
