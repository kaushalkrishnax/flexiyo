import 'dart:typed_data';

import 'package:flexiyo/features/p2p_transfer/models/p2p_signal_message.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_chunk_protocol.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_ice_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('P2pSignalMessage', () {
    test('serializes and parses lightweight invite without ICE or timeout', () {
      final invite = P2pSignalMessage.createInvite(
        transferId: 'inv-123',
        nowMs: 1766335000000,
        file: const P2pFileMetadata(
          name: 'archive.zip',
          size: 1073741824,
          mime: 'application/zip',
          sha256: null,
        ),
      );
      final envelope = invite.toEnvelopeString();
      expect(envelope.startsWith(kP2pFilePrefix), isTrue);
      expect(envelope.contains('"rtc"'), isFalse);
      expect(envelope.contains('"expiresAt"'), isFalse);

      final parsed = P2pSignalMessage.tryParse(envelope);
      expect(parsed, isNotNull);
      expect(parsed!.type, P2pSignalType.invite);
      expect(parsed.transferId, 'inv-123');
      expect(parsed.createdAt, 1766335000000);
      expect(parsed.expiresAt, isNull);
      expect(parsed.file?.name, 'archive.zip');
      expect(parsed.file?.size, 1073741824);
      expect(parsed.rtc, isNull);
    });

    test('serializes and parses offer matching schema v1', () {
      final offer = P2pSignalMessage.createOffer(
        transferId: 'abc-123',
        nowMs: 1766247000000,
        ttlMs: 180000,
        file: const P2pFileMetadata(
          name: 'video.mp4',
          size: 1073741824,
          mime: 'video/mp4',
          chunkSize: 65536,
          totalChunks: 16384,
          sha256: null,
        ),
        rtc: const P2pRtcPayload(
          sdp: 'v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\n',
          sdpType: 'offer',
          iceComplete: true,
        ),
      );

      final envelope = offer.toEnvelopeString();
      expect(envelope.startsWith(kP2pFilePrefix), isTrue);

      final parsed = P2pSignalMessage.tryParse(envelope);
      expect(parsed, isNotNull);
      expect(parsed!.v, 1);
      expect(parsed.type, P2pSignalType.offer);
      expect(parsed.transferId, 'abc-123');
      expect(parsed.createdAt, 1766247000000);
      expect(parsed.expiresAt, 1766247180000);
      expect(parsed.file?.name, 'video.mp4');
      expect(parsed.file?.size, 1073741824);
      expect(parsed.file?.chunkSize, 65536);
      expect(parsed.file?.totalChunks, 16384);
      expect(parsed.rtc?.sdpType, 'offer');
      expect(parsed.rtc?.iceComplete, isTrue);
      expect(parsed.config?.ordered, isTrue);
      expect(parsed.config?.stunServers, kDefaultStunServers);
      expect(parsed.isExpiredAt(1766247179999), isFalse);
      expect(parsed.isExpiredAt(1766247180001), isTrue);
    });

    test('serializes and parses answer and status payloads', () {
      final answer = P2pSignalMessage.createAnswer(
        transferId: 'abc-123',
        nowMs: 1766247010000,
        rtc: const P2pRtcPayload(
          sdp: 'v=0\r\n',
          sdpType: 'answer',
          iceComplete: true,
        ),
      );
      final parsedAnswer = P2pSignalMessage.tryParse(answer.toEnvelopeString());
      expect(parsedAnswer?.type, P2pSignalType.answer);
      expect(parsedAnswer?.rtc?.sdpType, 'answer');

      final status = P2pSignalMessage.createStatus(
        transferId: 'abc-123',
        status: 'completed',
        sha256: 'deadbeef',
        nowMs: 1766247099000,
      );
      final parsedStatus = P2pSignalMessage.tryParse(status.toEnvelopeString());
      expect(parsedStatus?.type, P2pSignalType.status);
      expect(parsedStatus?.status, 'completed');
      expect(parsedStatus?.sha256, 'deadbeef');
    });

    test('returns null for non matching or malformed messages', () {
      expect(P2pSignalMessage.tryParse(null), isNull);
      expect(P2pSignalMessage.tryParse('hello'), isNull);
      expect(P2pSignalMessage.tryParse('$kP2pFilePrefix{not-json'), isNull);
      expect(
          P2pSignalMessage.tryParse('$kP2pFilePrefix{"type":"offer"}'), isNull);
    });
  });

  group('P2pChunkFrame and P2pStreamingHasher', () {
    test('round trips binary chunk index and payload', () {
      final payload = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
      final frame = P2pChunkFrame.encode(42, payload);
      final decoded = P2pChunkFrame.decode(frame);
      expect(decoded, isNotNull);
      expect(decoded!.index, 42);
      expect(decoded.payload, payload);
    });

    test('computes incremental sha256 digest', () {
      final hasher = P2pStreamingHasher();
      hasher.add(Uint8List.fromList('abc'.codeUnits));
      expect(
        hasher.finalizeHex(),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });
  });

  group('P2pIceDiagnosticsParser', () {
    test('classifies IPv4 and IPv6 host, srflx, and relay candidates', () {
      const sdp = '''
v=0
a=candidate:1 1 udp 2122260223 192.168.1.10 50000 typ host
a=candidate:2 1 udp 2122262783 2405:201:1234::1 50001 typ host
a=candidate:3 1 udp 1686052607 103.10.20.30 50002 typ srflx raddr 192.168.1.10 rport 50000
a=candidate:4 1 udp 41885439 203.0.113.1 3478 typ relay raddr 103.10.20.30 rport 50002
''';
      final diag =
          P2pIceDiagnosticsParser.parseFromSdp(sdp, gatheringDurationMs: 420);
      expect(diag.hostCount, 2);
      expect(diag.srflxCount, 1);
      expect(diag.relayCount, 1);
      expect(diag.ipv4Count, 3);
      expect(diag.ipv6Count, 1);
      expect(diag.totalCandidates, 4);
      expect(diag.gatheringDurationMs, 420);
    });
  });
}
