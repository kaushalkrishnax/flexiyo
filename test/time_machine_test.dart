import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/time_machine/time_machine_controller.dart';
import 'package:flexiyo/features/time_machine/zip_archive_reader.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _buildStoreZip(Map<String, List<int>> files) {
  final out = BytesBuilder();
  final cd = BytesBuilder();
  var count = 0;

  for (final entry in files.entries) {
    final nameBytes = utf8.encode(entry.key);
    final data = Uint8List.fromList(entry.value);
    final lfhOffset = out.length;

    final lfh = ByteData(30 + nameBytes.length);
    lfh.setUint32(0, 0x04034b50, Endian.little);
    lfh.setUint16(4, 20, Endian.little);
    lfh.setUint16(6, 0x0800 | 0x0008, Endian.little);
    lfh.setUint16(8, 0, Endian.little);
    lfh.setUint16(26, nameBytes.length, Endian.little);
    for (var i = 0; i < nameBytes.length; i += 1) {
      lfh.setUint8(30 + i, nameBytes[i]);
    }
    out.add(lfh.buffer.asUint8List());
    out.add(data);

    final dd = ByteData(16);
    dd.setUint32(0, 0x08074b50, Endian.little);
    dd.setUint32(4, 0, Endian.little);
    dd.setUint32(8, data.length, Endian.little);
    dd.setUint32(12, data.length, Endian.little);
    out.add(dd.buffer.asUint8List());

    final cdh = ByteData(46 + nameBytes.length);
    cdh.setUint32(0, 0x02014b50, Endian.little);
    cdh.setUint16(4, 20, Endian.little);
    cdh.setUint16(6, 20, Endian.little);
    cdh.setUint16(8, 0x0800 | 0x0008, Endian.little);
    cdh.setUint16(10, 0, Endian.little);
    cdh.setUint32(20, data.length, Endian.little);
    cdh.setUint32(24, data.length, Endian.little);
    cdh.setUint16(28, nameBytes.length, Endian.little);
    cdh.setUint32(42, lfhOffset, Endian.little);
    for (var i = 0; i < nameBytes.length; i += 1) {
      cdh.setUint8(46 + i, nameBytes[i]);
    }
    cd.add(cdh.buffer.asUint8List());
    count += 1;
  }

  final cdOffset = out.length;
  final cdBytes = cd.toBytes();
  out.add(cdBytes);

  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054b50, Endian.little);
  eocd.setUint16(8, count, Endian.little);
  eocd.setUint16(10, count, Endian.little);
  eocd.setUint32(12, cdBytes.length, Endian.little);
  eocd.setUint32(16, cdOffset, Endian.little);
  out.add(eocd.buffer.asUint8List());
  return out.toBytes();
}

void main() {
  test('rejects Zip Slip archive paths', () {
    expect(() => ZipArchiveReader.validatePath('../evil.json'),
        throwsA(isA<ZipSlipException>()));
    expect(() => ZipArchiveReader.validatePath('/abs/path.json'),
        throwsA(isA<ZipSlipException>()));
    expect(() => ZipArchiveReader.validatePath(r'a\b.json'),
        throwsA(isA<ZipSlipException>()));
    expect(() => ZipArchiveReader.validatePath('a\u0000b'),
        throwsA(isA<ZipSlipException>()));
    expect(ZipArchiveReader.validatePath('manifest.json'), 'manifest.json');
  });

  test('offline vault round trip and Time Machine exit clears MK', () async {
    const userId = 'u1';
    const profileId = 'p1';
    const mnemonic =
        'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
    final mk = KeyVaultCrypto.generateMasterKey();
    final blob = await KeyVaultCrypto.wrapMasterKey(
      userId: userId,
      masterKey: mk,
      mnemonic: mnemonic,
      kdfParams: const VaultKdfParams(
        memoryKib: 1024,
        iterations: 1,
        parallelism: 1,
        hashLength: 32,
      ),
    );
    final wrappedChatKey = await KeyVaultCrypto.wrapScopedKey(
      masterKey: mk,
      scopeType: 'chat_epoch',
      scopeId: 'c1',
      epoch: 1,
      keyBytes: Uint8List.fromList(List<int>.filled(32, 7)),
    );

    final tmpDir = await Directory.systemTemp.createTemp('tm_test_');
    final zipFile = File('${tmpDir.path}/export.zip');
    try {
      final zipBytes = _buildStoreZip({
        'manifest.json': utf8.encode(jsonEncode({
          'schema_version': 1,
          'user_id': userId,
          'profile_id': profileId,
          'snapshot_at': 1700000000,
        })),
        'key_blob.json': utf8.encode(jsonEncode({
          'encrypted_mk': blob.encryptedMk,
          'salt': blob.salt,
          'kdf_algo': blob.kdfAlgo,
          'kdf_params': blob.kdfParams,
          'cipher_algo': blob.cipherAlgo,
        })),
        '$profileId/keys/wrapped_keys.json': utf8.encode(jsonEncode({
          'chat_key_epochs': [
            {
              'scopeType': 'chat_epoch',
              'scopeId': 'c1',
              'epoch': 1,
              'wrappedKey': wrappedChatKey,
            },
          ],
          'flick_keys': [],
          'private_feed_keys': [],
          'media_keys': [],
        })),
        '$profileId/profile/profile_info.json':
            utf8.encode(jsonEncode({'username': 'alice'})),
        '$profileId/profile/followers.json': utf8.encode('[]'),
        '$profileId/profile/following.json': utf8.encode('[]'),
        '$profileId/profile/close_friends.json': utf8.encode('[]'),
        '$profileId/chats/index.json': utf8.encode(jsonEncode({'chats': []})),
      });
      await zipFile.writeAsBytes(zipBytes, flush: true);

      final ctrl = TimeMachineController();
      await ctrl.openArchiveFile(zipFile.path);
      expect(ctrl.isArchiveLoaded, isTrue);
      expect(ctrl.isUnlocked, isFalse);

      await ctrl.unlockWithPassphrase(mnemonic);
      expect(ctrl.isUnlocked, isTrue);
      expect(ctrl.profileInfo?['username'], 'alice');
      expect(ctrl.getUnwrappedKey('chat_epoch', 'c1', 1), isNotNull);

      await ctrl.exitSession();
      expect(ctrl.isUnlocked, isFalse);
      expect(ctrl.isArchiveLoaded, isFalse);
      expect(ctrl.getUnwrappedKey('chat_epoch', 'c1', 1), isNull);

      await ctrl.openArchiveFile(zipFile.path);
      expect(ctrl.isUnlocked, isFalse);
      await ctrl.exitSession();
      ctrl.dispose();
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });
}
