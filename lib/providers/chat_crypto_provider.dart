
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/chat_crypto_service.dart';
import 'package:flexiyo/services/device_pairing_service.dart';
import 'package:flexiyo/services/flick_crypto_service.dart';
import 'package:flexiyo/storage/local_chat_key_store.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final localChatKeyStoreProvider =
    Provider<LocalChatKeyStore>((ref) {
  return LocalChatKeyStore(ref.watch(secureKeysProvider));
});

final chatCryptoProvider =
    Provider<ChatCryptoService>((ref) {
  return ChatCryptoService(
    api: ref.watch(apiServiceProvider),
    store: ref.watch(localChatKeyStoreProvider),
  );
});

final devicePairingProvider = Provider<DevicePairingService>((ref) {
  return DevicePairingService(
    api: ref.watch(apiServiceProvider),
    store: ref.watch(localChatKeyStoreProvider),
    crypto: ref.watch(chatCryptoProvider),
  );
});

final flickCryptoProvider = Provider<FlickCryptoService>((ref) {
  return FlickCryptoService(
    api: ref.watch(apiServiceProvider),
    store: ref.watch(localChatKeyStoreProvider),
    chatCrypto: ref.watch(chatCryptoProvider),
  );
});
