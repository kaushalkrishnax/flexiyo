import 'dart:io';

import 'package:flexiyo/features/key_vault/bip39_service.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/time_machine/zip_archive_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

// Transient in memory archive session with zero network, DB, or persistent key storage.
class TimeMachineController extends ChangeNotifier {
  ZipArchiveReader? _archive;
  Uint8List? _masterKey;
  final Map<String, Uint8List> _unwrappedKeys = {};
  final List<File> _tempMediaFiles = [];
  bool _disposed = false;

  Map<String, dynamic>? manifest;
  Map<String, dynamic>? keyBlob;
  Map<String, dynamic>? profileInfo;
  List<Map<String, dynamic>> followers = const [];
  List<Map<String, dynamic>> following = const [];
  List<Map<String, dynamic>> closeFriends = const [];
  List<Map<String, dynamic>> flicks = const [];
  List<Map<String, dynamic>> chatsIndex = const [];

  bool get isArchiveLoaded => manifest != null && keyBlob != null;
  bool get isUnlocked => _masterKey != null;

  String get profileId => (manifest?['profile_id'] as String?) ?? '';
  int get snapshotAt => (manifest?['snapshot_at'] as num?)?.toInt() ?? 0;

  Future<void> openArchiveFile(String filePath) async {
    await exitSession();
    final reader = await ZipArchiveReader.openFile(filePath);
    try {
      final loadedManifest = await reader.readJson('manifest.json');
      final loadedKeyBlob = await reader.readJson('key_blob.json');
      if (loadedManifest is! Map<String, dynamic> ||
          (loadedManifest['schema_version'] as num?)?.toInt() != 1) {
        throw const FormatException(
            'Unsupported export archive manifest version');
      }
      if (loadedKeyBlob is! Map<String, dynamic>) {
        throw const FormatException('Missing key_blob.json in export archive');
      }
      _archive = reader;
      manifest = loadedManifest;
      keyBlob = loadedKeyBlob;
      notifyListeners();
    } catch (_) {
      await reader.close();
      rethrow;
    }
  }

  Future<void> unlockWithPassphrase(String mnemonic) async {
    final reader = _archive;
    final currentManifest = manifest;
    final currentKeyBlob = keyBlob;
    if (reader == null || currentManifest == null || currentKeyBlob == null) {
      throw StateError('No export archive loaded');
    }

    final normalized = Bip39Service.normalizeMnemonic(mnemonic);
    final userId = currentManifest['user_id'] as String;
    final mk = await KeyVaultCrypto.unwrapMasterKey(
      userId: userId,
      mnemonic: normalized,
      blob: EncryptedVaultBlob.fromJson(currentKeyBlob),
    );
    _masterKey = mk;

    final wrappedDoc =
        await reader.readJson('$profileId/keys/wrapped_keys.json');
    if (wrappedDoc is Map<String, dynamic>) {
      for (final groupKey in const [
        'chat_key_epochs',
        'flick_keys',
        'private_feed_keys',
        'media_keys',
      ]) {
        final rawList = wrappedDoc[groupKey];
        if (rawList is! List) continue;
        for (final entry in rawList) {
          if (entry is! Map<String, dynamic>) continue;
          final scopeType =
              (entry['scopeType'] ?? entry['scope_type']) as String;
          final scopeId = (entry['scopeId'] ?? entry['scope_id']) as String;
          final epoch = ((entry['epoch'] as num?)?.toInt()) ?? 0;
          final wrappedKey =
              (entry['wrappedKey'] ?? entry['wrapped_key']) as String;
          final unwrapped = await KeyVaultCrypto.unwrapScopedKey(
            masterKey: mk,
            scopeType: scopeType,
            scopeId: scopeId,
            epoch: epoch,
            wrappedKeyJson: wrappedKey,
          );
          _unwrappedKeys['$scopeType:$scopeId:$epoch'] = unwrapped;
        }
      }
    }

    profileInfo = await reader.readJson('$profileId/profile/profile_info.json')
        as Map<String, dynamic>?;
    followers =
        _asMapList(await reader.readJson('$profileId/profile/followers.json'));
    following =
        _asMapList(await reader.readJson('$profileId/profile/following.json'));
    closeFriends = _asMapList(
        await reader.readJson('$profileId/profile/close_friends.json'));

    final loadedFlicks = <Map<String, dynamic>>[];
    final flickPrefix = '$profileId/flicks/';
    for (final name in reader.entryNames) {
      if (name.startsWith(flickPrefix) &&
          name.endsWith('.json') &&
          !name.contains('/media/')) {
        final json = await reader.readJson(name);
        if (json is Map<String, dynamic>) {
          loadedFlicks.add(json);
        }
      }
    }
    flicks = loadedFlicks;

    final chatsDoc = await reader.readJson('$profileId/chats/index.json');
    chatsIndex = chatsDoc is Map<String, dynamic>
        ? _asMapList(chatsDoc['chats'])
        : const [];

    notifyListeners();
  }

  Future<List<Map<String, dynamic>>> loadChatMessagesPage(
    String chatId,
    int page,
  ) async {
    final reader = _archive;
    if (reader == null || !isUnlocked) return const [];
    final data =
        await reader.readJson('$profileId/chats/$chatId/messages-$page.json');
    return _asMapList(data);
  }

  Future<Map<String, dynamic>?> loadPinnedMessage(String chatId) async {
    final reader = _archive;
    if (reader == null || !isUnlocked) return null;
    final data =
        await reader.readJson('$profileId/chats/$chatId/pinned_message.json');
    return data is Map<String, dynamic> ? data : null;
  }

  Future<Uint8List?> readArchiveMediaBytes(String relativePath) async {
    final reader = _archive;
    if (reader == null || !isUnlocked) return null;
    return reader.readBytes(relativePath);
  }

  Future<File?> createEphemeralTempMediaFile(
    String relativePath,
    String ext,
  ) async {
    final bytes = await readArchiveMediaBytes(relativePath);
    if (bytes == null) return null;
    final dir = await getTemporaryDirectory();
    final temp = File(
      '${dir.path}/tm_${DateTime.now().microsecondsSinceEpoch}.$ext',
    );
    await temp.writeAsBytes(bytes, flush: true);
    _tempMediaFiles.add(temp);
    return temp;
  }

  Future<void> clearTempMediaFiles() async {
    for (final file in _tempMediaFiles) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    _tempMediaFiles.clear();
  }

  Uint8List? getUnwrappedKey(String scopeType, String scopeId, int epoch) =>
      _unwrappedKeys['$scopeType:$scopeId:$epoch'];

  Future<void> exitSession({bool notify = true}) async {
    if (_masterKey != null) {
      KeyVaultCrypto.zeroBytes(_masterKey!);
      _masterKey = null;
    }
    for (final buf in _unwrappedKeys.values) {
      KeyVaultCrypto.zeroBytes(buf);
    }
    _unwrappedKeys.clear();
    await clearTempMediaFiles();
    await _archive?.close();
    _archive = null;
    manifest = null;
    keyBlob = null;
    profileInfo = null;
    followers = const [];
    following = const [];
    closeFriends = const [];
    flicks = const [];
    chatsIndex = const [];
    if (notify && !_disposed) {
      notifyListeners();
    }
  }

  static List<Map<String, dynamic>> _asMapList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map<String, dynamic>>().toList(growable: false);
  }

  @override
  void dispose() {
    _disposed = true;
    exitSession(notify: false);
    super.dispose();
  }
}
