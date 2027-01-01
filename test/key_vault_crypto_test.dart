import 'dart:typed_data';

import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const fastParams = VaultKdfParams(
    memoryKib: 1024,
    iterations: 1,
    parallelism: 1,
    hashLength: 32,
  );

  test('offline passphrase wrap and unwrap round trip rejects wrong phrase',
      () async {
    final mk = KeyVaultCrypto.generateMasterKey();
    final blob = await KeyVaultCrypto.wrapMasterKey(
      userId: 'user-1',
      masterKey: mk,
      mnemonic:
          'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about',
      kdfParams: fastParams,
    );

    final unwrapped = await KeyVaultCrypto.unwrapMasterKey(
      userId: 'user-1',
      mnemonic:
          'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about',
      blob: blob,
    );
    expect(unwrapped, equals(mk));

    await expectLater(
      KeyVaultCrypto.unwrapMasterKey(
        userId: 'user-1',
        mnemonic:
            'legal winner thank year wave sausage worth useful legal winner thank yellow',
        blob: blob,
      ),
      throwsA(anything),
    );
  });

  test(
      'recovery wrap and unwrap round trip rejects wrong password and wrong pepper',
      () async {
    final mk = KeyVaultCrypto.generateMasterKey();
    final pepper = KeyVaultCrypto.randomBytes(32);
    final wrongPepper = KeyVaultCrypto.randomBytes(32);
    final recoveryBlob = await KeyVaultCrypto.wrapMasterKeyForRecovery(
      userId: 'user-1',
      masterKey: mk,
      password: 'correct-horse-battery-staple',
      perUserPepper: pepper,
      kdfParams: fastParams,
    );

    final unwrapped = await KeyVaultCrypto.unwrapMasterKeyFromRecovery(
      userId: 'user-1',
      password: 'correct-horse-battery-staple',
      perUserPepper: pepper,
      recoveryBlob: recoveryBlob.recoveryBlob,
      recoverySalt: recoveryBlob.recoverySalt,
      recoveryKdfAlgo: recoveryBlob.recoveryKdfAlgo,
      recoveryKdfParams: recoveryBlob.recoveryKdfParams,
    );
    expect(unwrapped, equals(mk));

    await expectLater(
      KeyVaultCrypto.unwrapMasterKeyFromRecovery(
        userId: 'user-1',
        password: 'wrong-password',
        perUserPepper: pepper,
        recoveryBlob: recoveryBlob.recoveryBlob,
        recoverySalt: recoveryBlob.recoverySalt,
        recoveryKdfAlgo: recoveryBlob.recoveryKdfAlgo,
        recoveryKdfParams: recoveryBlob.recoveryKdfParams,
      ),
      throwsA(anything),
    );

    await expectLater(
      KeyVaultCrypto.unwrapMasterKeyFromRecovery(
        userId: 'user-1',
        password: 'correct-horse-battery-staple',
        perUserPepper: wrongPepper,
        recoveryBlob: recoveryBlob.recoveryBlob,
        recoverySalt: recoveryBlob.recoverySalt,
        recoveryKdfAlgo: recoveryBlob.recoveryKdfAlgo,
        recoveryKdfParams: recoveryBlob.recoveryKdfParams,
      ),
      throwsA(anything),
    );

    final copy = Uint8List.fromList(mk);
    KeyVaultCrypto.zeroBytes(copy);
    expect(copy.every((b) => b == 0), isTrue);
  });
}
