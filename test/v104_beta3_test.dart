import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/models/user.dart';
import 'package:flexiyo/services/klipy_service.dart';
import 'package:flexiyo/services/pairing_qr_code.dart';
import 'package:flexiyo/widgets/conversation/message_effects.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all 5 message effects resolve by id', () {
    for (final id in ['hearts', 'fire', 'water', 'pet_fur', 'sparkle']) {
      final effect = MessageEffectType.fromId(id);
      expect(effect, isNotNull);
      expect(effect!.id, id);
    }
    expect(MessageEffectType.fromId('unknown'), isNull);
  });

  test('PairingTokenUri round-trips pairingId and pairingSecret', () {
    const uri = PairingTokenUri(
      pairingId: 'pair-123',
      pairingSecret: 'secret-abc_xyz',
    );
    final encoded = uri.toUriString();
    expect(encoded, startsWith('flexiyo://pair?'));
    final parsed = PairingTokenUri.tryParse(encoded);
    expect(parsed, isNotNull);
    expect(parsed!.pairingId, 'pair-123');
    expect(parsed.pairingSecret, 'secret-abc_xyz');
  });

  test('KlipyGif payload round-trips and hashes customer_id deterministically', () {
    const gif = KlipyGif(
      slug: 'happy-cat',
      url: 'https://cdn.klipy.com/cat.gif',
      previewUrl: 'https://cdn.klipy.com/cat_sm.gif',
      width: 320,
      height: 240,
    );
    final payload = gif.toMessagePayload();
    final parsed = KlipyGif.tryParsePayload(payload);
    expect(parsed, isNotNull);
    expect(parsed!.slug, 'happy-cat');
    expect(parsed.url, 'https://cdn.klipy.com/cat.gif');

    final h1 = KlipyService.customerIdForUser('user-42');
    final h2 = KlipyService.customerIdForUser('user-42');
    expect(h1, h2);
    expect(h1.length, 64);
  });

  test('Message and User parse effectId and emailVerified', () {
    final msg = Message.fromJson({
      'id': 'm1',
      'conversationId': 'c1',
      'senderId': 'u1',
      'createdAt': 1700000000,
      'effectId': 'sparkle',
    });
    expect(msg.effectId, 'sparkle');

    final user = User.fromJson({
      'id': 'u1',
      'username': 'alice',
      'emailVerified': false,
    });
    expect(user.emailVerified, isFalse);
  });
}
