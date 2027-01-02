import 'dart:convert';
import 'dart:typed_data';

import 'package:flexiyo/core/app_version.dart';
import 'package:flexiyo/features/backup/backup_crypto.dart';
import 'package:flexiyo/features/backup/backup_migration.dart';
import 'package:flexiyo/features/backup/backup_models.dart';
import 'package:flexiyo/features/backup/google_drive_backup_client.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/storage/local_chat_key_store.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:shared_preferences/shared_preferences.dart';

class BackupPreferences {
  BackupPreferences._();

  static const String frequencyKey = 'flexiyo.backup.frequency';
  static const String lastBackupAtKey = 'flexiyo.backup.last_at_ms';
  static const String lastBackupBytesKey = 'flexiyo.backup.last_bytes';
  static const String lastBackupStatusKey = 'flexiyo.backup.last_status';
  static const String appliedChunkHashesKey = 'flexiyo.backup.applied_hashes';
}

class _PreparedChunk {
  const _PreparedChunk({
    required this.chunkId,
    required this.collection,
    required this.sha256Hex,
    required this.plaintextBytes,
    required this.recordCount,
    required this.minTimestamp,
    required this.maxTimestamp,
  });

  final String chunkId;
  final String collection;
  final String sha256Hex;
  final Uint8List plaintextBytes;
  final int recordCount;
  final int minTimestamp;
  final int maxTimestamp;
}

class BackupService {
  BackupService({
    required SecureKeys secureKeys,
    GoogleDriveBackupClient? driveClient,
    LocalDb? localDb,
  })  : _secureKeys = secureKeys,
        _drive = driveClient ?? GoogleDriveBackupClient.instance,
        _db = localDb ?? LocalDb.instance;

  final SecureKeys _secureKeys;
  final GoogleDriveBackupClient _drive;
  final LocalDb _db;

  KeyVaultService get _vaultService => KeyVaultService(_secureKeys);

  static Future<void> clearLocalSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(BackupPreferences.frequencyKey);
    await prefs.remove(BackupPreferences.lastBackupAtKey);
    await prefs.remove(BackupPreferences.lastBackupBytesKey);
    await prefs.remove(BackupPreferences.lastBackupStatusKey);
    await prefs.remove(BackupPreferences.appliedChunkHashesKey);
    await GoogleDriveBackupClient.instance.disconnect();
  }

  Future<BackupFrequency> getFrequency() async {
    final prefs = await SharedPreferences.getInstance();
    return BackupFrequency.fromId(
        prefs.getString(BackupPreferences.frequencyKey));
  }

  Future<void> setFrequency(BackupFrequency frequency) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(BackupPreferences.frequencyKey, frequency.id);
  }

  Future<({int? lastAtMs, int lastBytes, String? lastStatus})>
      loadLocalStats() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      lastAtMs: prefs.getInt(BackupPreferences.lastBackupAtKey),
      lastBytes: prefs.getInt(BackupPreferences.lastBackupBytesKey) ?? 0,
      lastStatus: prefs.getString(BackupPreferences.lastBackupStatusKey),
    );
  }

  Future<Uint8List> _requireBackupKey(String userId) async {
    final primaryVaultId = await _vaultService.readPrimaryVaultId(userId);
    final masterKey = await _vaultService.readMasterKey(
      userId: userId,
      vaultId: primaryVaultId,
    );
    if (masterKey == null || masterKey.isEmpty) {
      throw StateError('Unlock your Key Vault before backing up or restoring.');
    }
    try {
      return await BackupCrypto.deriveBackupKey(masterKey);
    } finally {
      KeyVaultCrypto.zeroBytes(masterKey);
    }
  }

  Future<RemoteBackupSummary?> inspectRemoteBackup({
    required String userId,
    bool interactive = false,
  }) async {
    final file = await _drive.findFileByName(
      backupManifestFileName,
      interactive: interactive,
    );
    if (file == null) return null;

    final rawText = await _drive.downloadTextFile(
      file.id,
      interactive: interactive,
    );
    final json = jsonDecode(rawText) as Map<String, dynamic>;
    final envelope = BackupManifestEnvelope.fromJson(json);
    if (envelope.format != backupFormatId) {
      return null;
    }

    final backupKey = await _requireBackupKey(userId);
    String currentFingerprint;
    try {
      currentFingerprint = BackupCrypto.computeKeyFingerprint(backupKey);
    } finally {
      KeyVaultCrypto.zeroBytes(backupKey);
    }

    final compatibility =
        BackupMigrationPipeline.checkCompatibility(envelope.schemaVersion);
    return RemoteBackupSummary(
      driveFileId: file.id,
      modifiedTime: file.modifiedTime,
      envelope: envelope,
      compatibility: compatibility,
      matchesCurrentVault: envelope.keyFingerprint == currentFingerprint,
    );
  }

  Future<BackupRunResult> runBackup({
    required String userId,
    bool interactive = true,
    bool replaceIncompatibleVault = false,
    void Function(double progress, String status)? onProgress,
  }) async {
    onProgress?.call(0.05, 'Preparing encryption key...');
    final backupKey = await _requireBackupKey(userId);
    final fingerprint = BackupCrypto.computeKeyFingerprint(backupKey);
    final primaryVaultId = await _vaultService.readPrimaryVaultId(userId);
    final deviceId =
        await LocalChatKeyStore(_secureKeys).getOrCreateInstallationId();

    try {
      onProgress?.call(0.12, 'Checking existing backup...');
      final existingFile = await _drive.findFileByName(
        backupManifestFileName,
        interactive: interactive,
      );
      final initialModifiedTime = existingFile?.modifiedTime;

      BackupManifestPayload? remoteManifest;
      if (existingFile != null) {
        final rawText = await _drive.downloadTextFile(
          existingFile.id,
          interactive: interactive,
        );
        final envelope = BackupManifestEnvelope.fromJson(
          jsonDecode(rawText) as Map<String, dynamic>,
        );
        if (envelope.format == backupFormatId &&
            envelope.keyFingerprint == fingerprint) {
          remoteManifest = await _decryptManifestPayload(
            envelope: envelope,
            backupKey: backupKey,
          );
          if (remoteManifest.userId.isNotEmpty &&
              remoteManifest.userId != userId) {
            throw StateError(
              'The connected Google Drive backup belongs to a different Flexiyo account.',
            );
          }
        } else if (!replaceIncompatibleVault) {
          throw StateError(
            'Existing Google Drive backup uses a different Key Vault. Choose replace to start a fresh backup.',
          );
        }
      }

      onProgress?.call(0.22, 'Reading local messages and chats...');
      final messages = await _db.getAllMessagesForBackup();
      final chats = await _db.getAllChatsForBackup();
      final chatSettings = await _db.getAllChatSettingsForBackup();
      final userProfiles = await _db.getAllUserProfilesForBackup();

      final preparedChunks = <_PreparedChunk>[
        ..._chunkCollection(
          collection: BackupCollections.userProfiles,
          records: userProfiles,
          timestampKey: 'updated_at',
        ),
        ..._chunkCollection(
          collection: BackupCollections.chats,
          records: chats,
          timestampKey: 'last_message_at',
        ),
        ..._chunkCollection(
          collection: BackupCollections.chatSettings,
          records: chatSettings,
          timestampKey: null,
        ),
        ..._chunkCollection(
          collection: BackupCollections.messages,
          records: messages,
          timestampKey: 'created_at',
        ),
      ];

      final knownChunks = Map<String, BackupChunkMeta>.from(
        remoteManifest?.chunks ?? const {},
      );
      final hashesToChunk = <String, BackupChunkMeta>{
        for (final chunk in knownChunks.values) chunk.sha256Hex: chunk,
      };

      var uploadedCount = 0;
      var skippedCount = 0;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final activeChunkIdsByCollection = <String, List<String>>{
        for (final name in BackupCollections.all) name: <String>[],
      };

      final totalWork = preparedChunks.isEmpty ? 1 : preparedChunks.length;
      for (var i = 0; i < preparedChunks.length; i += 1) {
        final chunk = preparedChunks[i];
        final progress = 0.28 + (0.52 * ((i + 1) / totalWork));
        final existing = hashesToChunk[chunk.sha256Hex];
        if (existing != null) {
          skippedCount += 1;
          activeChunkIdsByCollection[chunk.collection]?.add(existing.chunkId);
          onProgress?.call(
            progress,
            'Skipping unchanged chunk ${i + 1} of ${preparedChunks.length}...',
          );
          continue;
        }

        onProgress?.call(
          progress,
          'Encrypting & uploading chunk ${i + 1} of ${preparedChunks.length}...',
        );
        final encrypted = await BackupCrypto.encryptBytes(
          backupKey: backupKey,
          plaintext: chunk.plaintextBytes,
          aad:
              '$backupFormatId:chunk:v$currentBackupSchemaVersion:${chunk.collection}:${chunk.chunkId}',
        );
        final envelopeBytes = utf8.encode(jsonEncode(encrypted.toJson()));
        final driveFileName =
            'flexiyo_chunk_${chunk.collection}_${chunk.chunkId}.enc';
        final uploaded = await _drive.uploadOrUpdateBytes(
          name: driveFileName,
          bytes: Uint8List.fromList(envelopeBytes),
          mimeType: 'application/octet-stream',
          interactive: interactive,
        );

        final meta = BackupChunkMeta(
          chunkId: chunk.chunkId,
          driveFileId: uploaded.id,
          collection: chunk.collection,
          sha256Hex: chunk.sha256Hex,
          byteSize: envelopeBytes.length,
          recordCount: chunk.recordCount,
          minTimestamp: chunk.minTimestamp,
          maxTimestamp: chunk.maxTimestamp,
          createdAtMs: nowMs,
          deviceId: deviceId,
        );
        knownChunks[chunk.chunkId] = meta;
        hashesToChunk[chunk.sha256Hex] = meta;
        activeChunkIdsByCollection[chunk.collection]?.add(chunk.chunkId);
        uploadedCount += 1;
      }

      onProgress?.call(0.84, 'Checking for concurrent device backups...');
      var mergedRemote = false;
      final latestCheck = await _drive.findFileByName(
        backupManifestFileName,
        interactive: interactive,
      );
      if (latestCheck != null &&
          initialModifiedTime != null &&
          latestCheck.modifiedTime != null &&
          latestCheck.modifiedTime!.isAfter(initialModifiedTime)) {
        mergedRemote = true;
        final latestRaw = await _drive.downloadTextFile(
          latestCheck.id,
          interactive: interactive,
        );
        final latestEnvelope = BackupManifestEnvelope.fromJson(
          jsonDecode(latestRaw) as Map<String, dynamic>,
        );
        if (latestEnvelope.format == backupFormatId &&
            latestEnvelope.keyFingerprint == fingerprint) {
          final latestPayload = await _decryptManifestPayload(
            envelope: latestEnvelope,
            backupKey: backupKey,
          );
          for (final entry in latestPayload.chunks.entries) {
            knownChunks.putIfAbsent(entry.key, () => entry.value);
            final list = activeChunkIdsByCollection[entry.value.collection];
            if (list != null && !list.contains(entry.key)) {
              list.add(entry.key);
            }
          }
        }
      }

      final passphrases = Map<String, SavedVaultPassphrase>.from(
        remoteManifest?.vaultPassphrases ?? const {},
      );
      if (primaryVaultId != null && primaryVaultId.isNotEmpty) {
        final cachedPhrase = await _vaultService.readCachedPassphrase(
          userId,
          vaultId: primaryVaultId,
        );
        if (cachedPhrase != null && cachedPhrase.isNotEmpty) {
          final version =
              await _vaultService.readLocalVaultVersion(userId) ?? 1;
          passphrases[primaryVaultId] = SavedVaultPassphrase(
            vaultId: primaryVaultId,
            mnemonic: cachedPhrase,
            vaultVersion: version,
            savedAtMs: nowMs,
          );
        }
      }

      final collections = <String, BackupCollectionState>{
        for (final name in BackupCollections.all)
          name: _buildCollectionState(
            name: name,
            chunkIds: activeChunkIdsByCollection[name] ?? const [],
            chunks: knownChunks,
          ),
      };

      final deviceTimes = Map<String, int>.from(
        remoteManifest?.deviceLastBackupMs ?? const {},
      );
      deviceTimes[deviceId] = nowMs;

      final payload = BackupManifestPayload(
        schemaVersion: currentBackupSchemaVersion,
        appVersion: appVersion,
        userId: userId,
        primaryVaultId: primaryVaultId,
        updatedAtMs: nowMs,
        collections: collections,
        chunks: knownChunks,
        vaultPassphrases: passphrases,
        deviceLastBackupMs: deviceTimes,
      );

      onProgress?.call(0.92, 'Saving encrypted manifest...');
      final manifestEnvelope = await _encryptManifestPayload(
        payload: payload,
        backupKey: backupKey,
        keyFingerprint: fingerprint,
      );
      final manifestBytes = Uint8List.fromList(
        utf8.encode(jsonEncode(manifestEnvelope.toJson())),
      );
      await _drive.uploadOrUpdateBytes(
        name: backupManifestFileName,
        bytes: manifestBytes,
        existingFileId: latestCheck?.id ?? existingFile?.id,
        mimeType: 'application/json',
        interactive: interactive,
      );

      final totalBytes = payload.totalBytes + manifestBytes.length;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(BackupPreferences.lastBackupAtKey, nowMs);
      await prefs.setInt(BackupPreferences.lastBackupBytesKey, totalBytes);
      await prefs.setString(
        BackupPreferences.lastBackupStatusKey,
        uploadedCount == 0
            ? 'Up to date ($skippedCount chunks unchanged)'
            : 'Backed up ($uploadedCount new, $skippedCount unchanged)',
      );
      onProgress?.call(1.0, 'Backup complete');

      return BackupRunResult(
        uploadedChunks: uploadedCount,
        skippedChunks: skippedCount,
        totalBytes: totalBytes,
        completedAtMs: nowMs,
        mergedRemoteChanges: mergedRemote,
      );
    } finally {
      KeyVaultCrypto.zeroBytes(backupKey);
    }
  }

  Future<RestoreRunResult> runRestore({
    required String userId,
    bool interactive = true,
    void Function(double progress, String status)? onProgress,
  }) async {
    onProgress?.call(0.05, 'Checking Google Drive backup...');
    final file = await _drive.findFileByName(
      backupManifestFileName,
      interactive: interactive,
    );
    if (file == null) {
      return const RestoreRunResult(
        restoredMessages: 0,
        restoredChats: 0,
        restoredChatSettings: 0,
        restoredProfiles: 0,
        unlockedPurgedVaults: 0,
        mismatchReason: RestoreMismatchReason.corrupted,
        errorMessage: 'No backup found in Google Drive appDataFolder.',
      );
    }

    final rawText = await _drive.downloadTextFile(
      file.id,
      interactive: interactive,
    );
    final envelope = BackupManifestEnvelope.fromJson(
      jsonDecode(rawText) as Map<String, dynamic>,
    );
    if (envelope.format != backupFormatId) {
      return const RestoreRunResult(
        restoredMessages: 0,
        restoredChats: 0,
        restoredChatSettings: 0,
        restoredProfiles: 0,
        unlockedPurgedVaults: 0,
        mismatchReason: RestoreMismatchReason.corrupted,
        errorMessage: 'Unrecognized backup format.',
      );
    }

    final compatibility =
        BackupMigrationPipeline.checkCompatibility(envelope.schemaVersion);
    if (compatibility == BackupCompatibility.unsupportedOlder ||
        compatibility == BackupCompatibility.unsupportedNewer) {
      return RestoreRunResult(
        restoredMessages: 0,
        restoredChats: 0,
        restoredChatSettings: 0,
        restoredProfiles: 0,
        unlockedPurgedVaults: 0,
        mismatchReason: RestoreMismatchReason.incompatibleSchema,
        errorMessage:
            'Backup schema v${envelope.schemaVersion} is incompatible with this version.',
      );
    }

    final backupKey = await _requireBackupKey(userId);
    try {
      final currentFingerprint = BackupCrypto.computeKeyFingerprint(backupKey);
      if (envelope.keyFingerprint != currentFingerprint) {
        return const RestoreRunResult(
          restoredMessages: 0,
          restoredChats: 0,
          restoredChatSettings: 0,
          restoredProfiles: 0,
          unlockedPurgedVaults: 0,
          mismatchReason: RestoreMismatchReason.differentVault,
          errorMessage:
              'This backup was encrypted with a different Key Vault. Unlock the matching vault or start a new backup.',
        );
      }

      onProgress?.call(0.15, 'Decrypting backup manifest...');
      final manifest = await _decryptManifestPayload(
        envelope: envelope,
        backupKey: backupKey,
      );
      if (manifest.userId.isNotEmpty && manifest.userId != userId) {
        return const RestoreRunResult(
          restoredMessages: 0,
          restoredChats: 0,
          restoredChatSettings: 0,
          restoredProfiles: 0,
          unlockedPurgedVaults: 0,
          mismatchReason: RestoreMismatchReason.differentAccount,
          errorMessage:
              'This backup belongs to a different Flexiyo account and cannot be restored here.',
        );
      }

      final prefs = await SharedPreferences.getInstance();
      final appliedHashes = (prefs.getStringList(
                BackupPreferences.appliedChunkHashesKey,
              ) ??
              const <String>[])
          .toSet();

      final chunks = manifest.chunks.values.toList()
        ..sort((a, b) => a.minTimestamp.compareTo(b.minTimestamp));

      var restoredMessages = 0;
      var restoredChats = 0;
      var restoredChatSettings = 0;
      var restoredProfiles = 0;

      final totalChunks = chunks.isEmpty ? 1 : chunks.length;
      for (var i = 0; i < chunks.length; i += 1) {
        final meta = chunks[i];
        final progress = 0.2 + (0.65 * ((i + 1) / totalChunks));
        if (appliedHashes.contains(meta.sha256Hex)) {
          onProgress?.call(
            progress,
            'Skipping already restored chunk ${i + 1} of ${chunks.length}...',
          );
          continue;
        }
        onProgress?.call(
          progress,
          'Restoring ${meta.collection} (${i + 1}/${chunks.length})...',
        );
        final rawChunk = await _drive.downloadTextFile(
          meta.driveFileId,
          interactive: interactive,
        );
        final blob = EncryptedBackupBlob.fromJson(
          jsonDecode(rawChunk) as Map<String, dynamic>,
        );
        final clearBytes = await BackupCrypto.decryptBytes(
          backupKey: backupKey,
          nonce: blob.nonce,
          ciphertext: blob.ciphertext,
          tag: blob.tag,
          aad:
              '$backupFormatId:chunk:v${envelope.schemaVersion}:${meta.collection}:${meta.chunkId}',
        );
        final rawRecords =
            (jsonDecode(utf8.decode(clearBytes)) as List<dynamic>)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
        final migrated = BackupMigrationPipeline.migrateRecords(
          collection: meta.collection,
          fromSchemaVersion: envelope.schemaVersion,
          records: rawRecords,
        );

        switch (meta.collection) {
          case BackupCollections.userProfiles:
            restoredProfiles += await _db.mergeUserProfiles(migrated);
          case BackupCollections.chats:
            restoredChats += await _db.mergeChats(migrated);
          case BackupCollections.chatSettings:
            restoredChatSettings += await _db.mergeChatSettings(migrated);
          case BackupCollections.messages:
            restoredMessages += await _db.mergeMessages(migrated);
          default:
            break;
        }

        appliedHashes.add(meta.sha256Hex);
      }

      await prefs.setStringList(
        BackupPreferences.appliedChunkHashesKey,
        appliedHashes.toList(),
      );

      onProgress?.call(0.9, 'Checking purged Key Vaults...');
      final unlockedPurged = await _unlockMatchingPurgedVaults(
        userId: userId,
        savedPassphrases: manifest.vaultPassphrases,
      );

      onProgress?.call(1.0, 'Restore complete');
      return RestoreRunResult(
        restoredMessages: restoredMessages,
        restoredChats: restoredChats,
        restoredChatSettings: restoredChatSettings,
        restoredProfiles: restoredProfiles,
        unlockedPurgedVaults: unlockedPurged,
        mismatchReason: RestoreMismatchReason.none,
      );
    } finally {
      KeyVaultCrypto.zeroBytes(backupKey);
    }
  }

  Future<int> _unlockMatchingPurgedVaults({
    required String userId,
    required Map<String, SavedVaultPassphrase> savedPassphrases,
  }) async {
    if (savedPassphrases.isEmpty) return 0;
    var unlockedCount = 0;
    try {
      final listRes = await _vaultService.listVaults();
      final vaults = (listRes['vaults'] as List<dynamic>? ?? const [])
          .cast<Map<String, dynamic>>();
      final alreadyUnlocked =
          (listRes['unlockedVaultIds'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .toSet();

      for (final vault in vaults) {
        if (vault['purgedAt'] == null) continue;
        final vaultId = vault['id']?.toString() ?? '';
        if (vaultId.isEmpty || alreadyUnlocked.contains(vaultId)) continue;
        final saved = savedPassphrases[vaultId];
        if (saved == null || saved.mnemonic.trim().isEmpty) continue;

        try {
          final blob = EncryptedVaultBlob.fromJson(vault);
          final mk = await KeyVaultCrypto.unwrapMasterKey(
            userId: userId,
            mnemonic: saved.mnemonic,
            blob: blob,
          );
          try {
            await _vaultService.storeMasterKey(
              mk,
              userId: userId,
              vaultId: vaultId,
              isPrimary: false,
            );
            await _vaultService.storePassphraseCache(
              userId: userId,
              mnemonic: saved.mnemonic,
              vaultVersion:
                  (vault['version'] as num?)?.toInt() ?? saved.vaultVersion,
              vaultId: vaultId,
              isPrimary: false,
            );
          } finally {
            KeyVaultCrypto.zeroBytes(mk);
          }
          await _vaultService.unlockVaultForSession(vaultId);
          unlockedCount += 1;
        } catch (_) {}
      }
    } catch (_) {}
    return unlockedCount;
  }

  List<_PreparedChunk> _chunkCollection({
    required String collection,
    required List<Map<String, dynamic>> records,
    required String? timestampKey,
  }) {
    if (records.isEmpty) return const [];
    final chunks = <_PreparedChunk>[];
    for (var start = 0;
        start < records.length;
        start += backupMaxRecordsPerChunk) {
      final end = (start + backupMaxRecordsPerChunk) < records.length
          ? (start + backupMaxRecordsPerChunk)
          : records.length;
      final slice = records.sublist(start, end);
      final encoded = Uint8List.fromList(utf8.encode(jsonEncode(slice)));
      final shaHex = BackupCrypto.computeSha256Hex(encoded);

      var minTs = 0;
      var maxTs = 0;
      if (timestampKey != null) {
        for (final row in slice) {
          final ts = (row[timestampKey] as num?)?.toInt() ?? 0;
          if (ts == 0) continue;
          if (minTs == 0 || ts < minTs) minTs = ts;
          if (ts > maxTs) maxTs = ts;
        }
      }

      chunks.add(
        _PreparedChunk(
          chunkId: shaHex.substring(0, 16),
          collection: collection,
          sha256Hex: shaHex,
          plaintextBytes: encoded,
          recordCount: slice.length,
          minTimestamp: minTs,
          maxTimestamp: maxTs,
        ),
      );
    }
    return chunks;
  }

  BackupCollectionState _buildCollectionState({
    required String name,
    required List<String> chunkIds,
    required Map<String, BackupChunkMeta> chunks,
  }) {
    if (name == BackupCollections.flicks ||
        name == BackupCollections.mediaBlobs) {
      return BackupCollectionState.empty(reserved: true);
    }
    var count = 0;
    var watermark = 0;
    for (final id in chunkIds) {
      final meta = chunks[id];
      if (meta == null) continue;
      count += meta.recordCount;
      if (meta.maxTimestamp > watermark) watermark = meta.maxTimestamp;
    }
    return BackupCollectionState(
      version: 1,
      recordCount: count,
      watermarkMs: watermark,
      chunkIds: chunkIds,
    );
  }

  Future<BackupManifestEnvelope> _encryptManifestPayload({
    required BackupManifestPayload payload,
    required Uint8List backupKey,
    required String keyFingerprint,
  }) async {
    final plaintext =
        Uint8List.fromList(utf8.encode(jsonEncode(payload.toJson())));
    final encrypted = await BackupCrypto.encryptBytes(
      backupKey: backupKey,
      plaintext: plaintext,
      aad: '$backupFormatId:manifest:v${payload.schemaVersion}',
    );
    return BackupManifestEnvelope(
      format: backupFormatId,
      schemaVersion: payload.schemaVersion,
      appVersion: payload.appVersion,
      keyFingerprint: keyFingerprint,
      vaultId: payload.primaryVaultId,
      updatedAtMs: payload.updatedAtMs,
      approxSizeBytes: payload.totalBytes,
      nonce: encrypted.nonce,
      ciphertext: encrypted.ciphertext,
      tag: encrypted.tag,
    );
  }

  Future<BackupManifestPayload> _decryptManifestPayload({
    required BackupManifestEnvelope envelope,
    required Uint8List backupKey,
  }) async {
    final clearBytes = await BackupCrypto.decryptBytes(
      backupKey: backupKey,
      nonce: envelope.nonce,
      ciphertext: envelope.ciphertext,
      tag: envelope.tag,
      aad: '$backupFormatId:manifest:v${envelope.schemaVersion}',
    );
    final rawJson = jsonDecode(utf8.decode(clearBytes)) as Map<String, dynamic>;
    return BackupMigrationPipeline.migrateManifest(rawJson);
  }
}
