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
  Future<void> deleteByPrefix(String prefix) async {
    _values.removeWhere((k, _) => k.startsWith(prefix));
  }

  @override
  Future<String?> readString(String key) async => _values[key];

  @override
  Future<void> saveString(String key, String value) async {
    _values[key] = value;
  }
}

class _StubApi extends ApiService {
  _StubApi() : super(SecureKeys.instance);
}

void main() {
  test('uses the base62 chat ID directly for messages from history', () async {
    const userId = 'user-2';
    const chatId = '0123456789abcdefghijAB';
    const messageId = 'message-2';
    const epoch = 3;
    final chatKey =
        Uint8List.fromList(List<int>.generate(32, (index) => 255 - index));
    final store = LocalChatKeyStore(_MemorySecureStore());
    await store.saveChatKey(
      userId: userId,
      chatId: chatId,
      epoch: epoch,
      key: chatKey,
    );
    final service = ChatCryptoService(api: _StubApi(), store: store);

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
