
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/conversation_crypto_service.dart';
import 'package:flexiyo/services/device_pairing_service.dart';
import 'package:flexiyo/storage/local_conversation_key_store.dart';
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
