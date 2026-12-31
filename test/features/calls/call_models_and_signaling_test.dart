import 'package:flexiyo/features/calls/models/call_models.dart';
import 'package:flexiyo/features/calls/models/call_signal_message.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CallSignalMessage', () {
    test('preserves forwarded group invitation metadata', () {
      const original = CallSignalMessage(
        callId: '11111111-1111-4111-8111-111111111111',
        callType: CallMediaType.video,
        status: CallSnapshotStatus.calling,
        startedAtMs: 1735000000000,
        isGroupCall: true,
        participantCount: 2,
        forwardCount: 1,
      );

      final parsed = CallSignalMessage.tryParse(original.toEnvelopeString());
      expect(parsed?.isGroupCall, isTrue);
      expect(parsed?.participantCount, 2);
      expect(parsed?.forwardCount, 1);
      expect(parsed?.titleLabel, 'Group Video Call');
    });

    test('round-trips video and voice envelopes', () {
      const original = CallSignalMessage(
        callId: '11111111-1111-4111-8111-111111111111',
        callType: CallMediaType.video,
        status: CallSnapshotStatus.ended,
        startedAtMs: 1735000000000,
        durationSeconds: 125,
      );

      final encoded = original.toEnvelopeString();
      expect(CallSignalMessage.isCallEnvelope(encoded), isTrue);

      final parsed = CallSignalMessage.tryParse(encoded);
      expect(parsed, isNotNull);
      expect(parsed!.callId, original.callId);
      expect(parsed.callType, CallMediaType.video);
      expect(parsed.status, CallSnapshotStatus.ended);
      expect(parsed.startedAtMs, original.startedAtMs);
      expect(parsed.durationSeconds, 125);
      expect(parsed.formatDuration(), '2m 5s');
    });

    test('returns null for non-call or malformed envelopes', () {
      expect(CallSignalMessage.tryParse(null), isNull);
      expect(CallSignalMessage.tryParse('hello'), isNull);
      expect(
          CallSignalMessage.tryParse('$kCallMessagePrefix{bad json'), isNull);
      expect(
        CallSignalMessage.tryParse('$kCallMessagePrefix{"callId":""}'),
        isNull,
      );
    });
  });

  group('CallSession state invariants', () {
    CallSession makeSession({
      required String callId,
      required CallPhase phase,
      bool isOutgoing = true,
      bool cameraOn = false,
      bool screenSharing = false,
    }) {
      const local = CallParticipant(
        profileId: 'me',
        username: 'alice',
        cameraOn: false,
      );
      const remote = CallParticipant(
        profileId: 'peer',
        username: 'bob',
        cameraOn: false,
      );
      return CallSession(
        callId: callId,
        chatId: 'chat-1',
        initialType: cameraOn ? CallMediaType.video : CallMediaType.voice,
        phase: phase,
        isOutgoing: isOutgoing,
        local: local.copyWith(cameraOn: cameraOn, screenSharing: screenSharing),
        remote: remote,
      );
    }

    test('isActive, isRinging, and isConnected reflect CallPhase accurately',
        () {
      expect(
        makeSession(callId: 'a', phase: CallPhase.idle).isActive,
        isFalse,
      );
      expect(
        makeSession(callId: 'a', phase: CallPhase.ended).isActive,
        isFalse,
      );
      expect(
        makeSession(callId: 'a', phase: CallPhase.outgoingRinging).isRinging,
        isTrue,
      );
      expect(
        makeSession(callId: 'a', phase: CallPhase.incomingRinging).isRinging,
        isTrue,
      );
      expect(
        makeSession(callId: 'a', phase: CallPhase.connecting).isConnected,
        isTrue,
      );
      expect(
        makeSession(callId: 'a', phase: CallPhase.connected).isConnected,
        isTrue,
      );
    });

    test('incoming group count excludes the still-ringing invitee', () {
      final session = makeSession(
        callId: 'group-call',
        phase: CallPhase.incomingRinging,
        isOutgoing: false,
      ).copyWith(
        isGroupCall: true,
        participants: const <CallParticipant>[
          CallParticipant(profileId: 'me', username: 'alice'),
          CallParticipant(profileId: 'caller', username: 'bob'),
          CallParticipant(profileId: 'other', username: 'cara'),
        ],
      );

      expect(session.joinedCount, 2);
    });

    test('incoming group count uses the live participant count', () {
      final session = makeSession(
        callId: 'group-call',
        phase: CallPhase.incomingRinging,
        isOutgoing: false,
      ).copyWith(
        isGroupCall: true,
        invitedParticipantCount: 4,
      );

      expect(session.joinedCount, 4);
    });

    test('simultaneous outgoing glare ordering is strictly antisymmetric', () {
      const idA = '00000000-0000-4000-8000-000000000001';
      const idB = '00000000-0000-4000-8000-000000000002';

      // Exactly one peer yields and accepts the lexicographically smaller callId.
      final aYields = idB.compareTo(idA) < 0;
      final bYields = idA.compareTo(idB) < 0;
      expect(aYields, isFalse);
      expect(bYields, isTrue);
      expect(aYields != bYields, isTrue);
    });

    test('screenSharing flag stays independent of cameraOn', () {
      final session = makeSession(
        callId: 's1',
        phase: CallPhase.connected,
        cameraOn: false,
        screenSharing: true,
      );
      expect(session.local.cameraOn, isFalse);
      expect(session.local.screenSharing, isTrue);

      final updated = session.copyWith(
        remote: session.remote.copyWith(screenSharing: true),
      );
      expect(updated.remote.cameraOn, isFalse);
      expect(updated.remote.screenSharing, isTrue);
    });
  });

  group('CallActionPayload', () {
    test('parses native notification payload cleanly', () {
      final payload = CallActionPayload.fromMap(<String, dynamic>{
        'action': 'answer',
        'callId': 'abc',
        'chatId': 'chat-9',
        'callType': 'video',
        'callerUsername': 'bob',
        'callerDisplayName': 'Bob',
        'callerAvatarUrl': 'https://example.com/a.png',
      });
      expect(payload.action, 'answer');
      expect(payload.callType, CallMediaType.video);
      expect(payload.callerUsername, 'bob');
    });
  });
}
