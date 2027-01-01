import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/chat_crypto_service.dart';
import 'package:flexiyo/storage/local_chat_key_store.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemorySecureStore implements SecureKeyValueStore {
  final Map<String, String> _values = {};

  @override
  Future<void> deleteString(String key) async {
    _values.remove(key);
  }

  @override
  Future<String?> readString(String key) async => _values[key];

  @override
  Future<void> saveString(String key, String value) async {
    _values[key] = value;
  }
}

class _EnvelopeApi extends ApiService {
  _EnvelopeApi(this.envelope) : super(SecureKeys.instance);

  final Map<String, dynamic> envelope;

  @override
  Future<Map<String, dynamic>> fetchChatKeyEnvelopes(
    String chatId, {
    int? epoch,
  }) async =>
      {
        'envelopes': [envelope]
      };
}

void main() {
  test('uses the base62 chat ID directly for messages from history', () async {
    const userId = 'user-2';
    const chatId = '0123456789abcdefghijAB';
    const messageId = 'message-2';
    const epoch = 3;
    const deviceId = 7;
    final chatKey =
        Uint8List.fromList(List<int>.generate(32, (index) => 255 - index));
    final store = LocalChatKeyStore(_MemorySecureStore());
    final x25519 = X25519();
    final identityPair = await x25519.newKeyPair();
    final identityPrivateKey = await identityPair.extractPrivateKeyBytes();
    final identityPublicKey = await identityPair.extractPublicKey();

    final ephemeralPair = await x25519.newKeyPair();
    final ephemeralPublicKey = await ephemeralPair.extractPublicKey();
    final sharedSecret = await x25519.sharedSecretKey(
      keyPair: ephemeralPair,
      remotePublicKey: SimplePublicKey(
        identityPublicKey.bytes,
        type: KeyPairType.x25519,
      ),
    );
    final envelopeNonce = Xchacha20.poly1305Aead().newNonce();
    final envelopeAad = utf8.encode(jsonEncode([
      'flexiyo-key-envelope-v2',
      chatId,
      epoch,
      deviceId,
    ]));
    final wrappingKey = await Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    ).deriveKey(
      secretKey: sharedSecret,
      nonce: envelopeNonce,
      info: envelopeAad,
    );
    final sealedKey = await Xchacha20.poly1305Aead().encrypt(
      chatKey,
      secretKey: wrappingKey,
      nonce: envelopeNonce,
      aad: envelopeAad,
    );
    final api = _EnvelopeApi({
      'epoch': epoch,
      'ephemeralPublicKey': base64Encode(ephemeralPublicKey.bytes),
      'nonce': base64Encode(envelopeNonce),
      'ciphertext': base64Encode(sealedKey.cipherText),
      'mac': base64Encode(sealedKey.mac.bytes),
    });
    final service = ChatCryptoService(api: api, store: store);
    await service.importAccountIdentityKeyPair(
      userId: userId,
      privateSeed: Uint8List.fromList(identityPrivateKey),
      deviceId: deviceId,
    );

    final messageNonce = Xchacha20.poly1305Aead().newNonce();
    final messageAad = utf8.encode(jsonEncode([
      'flexiyo-message-v2',
      chatId,
      messageId,
      epoch,
    ]));
    final encryptedMessage = await Xchacha20.poly1305Aead().encrypt(
      utf8.encode('new message opens from offline history'),
      secretKey: SecretKey(chatKey),
      nonce: messageNonce,
      aad: messageAad,
    );

    final plaintext = await service.decryptMessage(
      userId: userId,
      chatId: chatId,
      messageId: messageId,
      keyEpoch: epoch,
      ciphertext: base64Encode(encryptedMessage.cipherText),
      nonce: base64Encode(messageNonce),
      authTag: base64Encode(encryptedMessage.mac.bytes),
    );

    expect(plaintext, 'new message opens from offline history');
  });
}
