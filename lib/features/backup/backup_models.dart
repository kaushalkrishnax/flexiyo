import 'package:flutter/foundation.dart';

const int currentBackupSchemaVersion = 1;
const int minSupportedBackupSchemaVersion = 1;
const int backupVersionLookback = 2;
const String backupManifestFileName = 'flexiyo_backup_manifest_v1.json';
const String backupFormatId = 'flexiyo-gdrive-backup';
const int backupMaxRecordsPerChunk = 250;

class BackupCollections {
  BackupCollections._();

  static const String messages = 'messages';
  static const String chats = 'chats';
  static const String chatSettings = 'chat_settings';
  static const String userProfiles = 'user_profiles';
  static const String flicks = 'flicks';
  static const String mediaBlobs = 'media_blobs';

  static const List<String> all = [
    messages,
    chats,
    chatSettings,
    userProfiles,
    flicks,
    mediaBlobs,
  ];
}

enum BackupFrequency {
  manual('manual', 'Manual only'),
  daily('daily', 'Daily'),
  weekly('weekly', 'Weekly');

  const BackupFrequency(this.id, this.label);

  final String id;
  final String label;

  static BackupFrequency fromId(String? raw) {
    for (final value in BackupFrequency.values) {
      if (value.id == raw) return value;
    }
    return BackupFrequency.manual;
  }

  Duration? get interval {
    return switch (this) {
      BackupFrequency.manual => null,
      BackupFrequency.daily => const Duration(days: 1),
      BackupFrequency.weekly => const Duration(days: 7),
    };
  }
}

class BackupChunkMeta {
  const BackupChunkMeta({
    required this.chunkId,
    required this.driveFileId,
    required this.collection,
    required this.sha256Hex,
    required this.byteSize,
    required this.recordCount,
    required this.minTimestamp,
    required this.maxTimestamp,
    required this.createdAtMs,
    required this.deviceId,
  });

  final String chunkId;
  final String driveFileId;
  final String collection;
  final String sha256Hex;
  final int byteSize;
  final int recordCount;
  final int minTimestamp;
  final int maxTimestamp;
  final int createdAtMs;
  final String deviceId;

  Map<String, dynamic> toJson() => {
        'chunk_id': chunkId,
        'drive_file_id': driveFileId,
        'collection': collection,
        'sha256': sha256Hex,
        'byte_size': byteSize,
        'record_count': recordCount,
        'min_ts': minTimestamp,
        'max_ts': maxTimestamp,
        'created_at': createdAtMs,
        'device_id': deviceId,
      };

  static BackupChunkMeta fromJson(Map<String, dynamic> json) => BackupChunkMeta(
        chunkId: json['chunk_id'] as String,
        driveFileId: json['drive_file_id'] as String,
        collection: json['collection'] as String,
        sha256Hex: json['sha256'] as String,
        byteSize: (json['byte_size'] as num?)?.toInt() ?? 0,
        recordCount: (json['record_count'] as num?)?.toInt() ?? 0,
        minTimestamp: (json['min_ts'] as num?)?.toInt() ?? 0,
        maxTimestamp: (json['max_ts'] as num?)?.toInt() ?? 0,
        createdAtMs: (json['created_at'] as num?)?.toInt() ?? 0,
        deviceId: (json['device_id'] as String?) ?? '',
      );
}

class BackupCollectionState {
  const BackupCollectionState({
    required this.version,
    required this.recordCount,
    required this.watermarkMs,
    required this.chunkIds,
    this.reserved = false,
  });

  final int version;
  final int recordCount;
  final int watermarkMs;
  final List<String> chunkIds;
  final bool reserved;

  Map<String, dynamic> toJson() => {
        'version': version,
        'record_count': recordCount,
        'watermark_ms': watermarkMs,
        'chunk_ids': chunkIds,
        if (reserved) 'reserved': true,
      };

  static BackupCollectionState empty(
          {int version = 1, bool reserved = false}) =>
      BackupCollectionState(
        version: version,
        recordCount: 0,
        watermarkMs: 0,
        chunkIds: const [],
        reserved: reserved,
      );

  static BackupCollectionState fromJson(Map<String, dynamic> json) =>
      BackupCollectionState(
        version: (json['version'] as num?)?.toInt() ?? 1,
        recordCount: (json['record_count'] as num?)?.toInt() ?? 0,
        watermarkMs: (json['watermark_ms'] as num?)?.toInt() ?? 0,
        chunkIds: (json['chunk_ids'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        reserved: json['reserved'] == true,
      );
}

class SavedVaultPassphrase {
  const SavedVaultPassphrase({
    required this.vaultId,
    required this.mnemonic,
    required this.vaultVersion,
    required this.savedAtMs,
  });

  final String vaultId;
  final String mnemonic;
  final int vaultVersion;
  final int savedAtMs;

  Map<String, dynamic> toJson() => {
        'vault_id': vaultId,
        'mnemonic': mnemonic,
        'vault_version': vaultVersion,
        'saved_at': savedAtMs,
      };

  static SavedVaultPassphrase fromJson(Map<String, dynamic> json) =>
      SavedVaultPassphrase(
        vaultId: json['vault_id'] as String,
        mnemonic: json['mnemonic'] as String,
        vaultVersion: (json['vault_version'] as num?)?.toInt() ?? 1,
        savedAtMs: (json['saved_at'] as num?)?.toInt() ?? 0,
      );
}

class BackupManifestPayload {
  const BackupManifestPayload({
    required this.schemaVersion,
    required this.appVersion,
    required this.userId,
    required this.primaryVaultId,
    required this.updatedAtMs,
    required this.collections,
    required this.chunks,
    required this.vaultPassphrases,
    required this.deviceLastBackupMs,
    this.extensions = const {},
  });

  final int schemaVersion;
  final String appVersion;
  final String userId;
  final String? primaryVaultId;
  final int updatedAtMs;
  final Map<String, BackupCollectionState> collections;
  final Map<String, BackupChunkMeta> chunks;
  final Map<String, SavedVaultPassphrase> vaultPassphrases;
  final Map<String, int> deviceLastBackupMs;
  final Map<String, dynamic> extensions;

  int get totalBytes =>
      chunks.values.fold<int>(0, (sum, chunk) => sum + chunk.byteSize);

  Map<String, dynamic> toJson() => {
        'schema_version': schemaVersion,
        'app_version': appVersion,
        'user_id': userId,
        'primary_vault_id': primaryVaultId,
        'updated_at': updatedAtMs,
        'collections': {
          for (final entry in collections.entries)
            entry.key: entry.value.toJson(),
        },
        'chunks': {
          for (final entry in chunks.entries) entry.key: entry.value.toJson(),
        },
        'vault_passphrases': {
          for (final entry in vaultPassphrases.entries)
            entry.key: entry.value.toJson(),
        },
        'device_last_backup_ms': deviceLastBackupMs,
        if (extensions.isNotEmpty) 'extensions': extensions,
      };

  static BackupManifestPayload fromJson(Map<String, dynamic> json) {
    final rawCollections =
        json['collections'] as Map<String, dynamic>? ?? const {};
    final rawChunks = json['chunks'] as Map<String, dynamic>? ?? const {};
    final rawPassphrases =
        json['vault_passphrases'] as Map<String, dynamic>? ?? const {};
    final rawDevices =
        json['device_last_backup_ms'] as Map<String, dynamic>? ?? const {};
    final rawExtensions =
        json['extensions'] as Map<String, dynamic>? ?? const {};

    return BackupManifestPayload(
      schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 1,
      appVersion: (json['app_version'] as String?) ?? '0.0.0',
      userId: (json['user_id'] as String?) ?? '',
      primaryVaultId: json['primary_vault_id'] as String?,
      updatedAtMs: (json['updated_at'] as num?)?.toInt() ?? 0,
      collections: {
        for (final entry in rawCollections.entries)
          entry.key: BackupCollectionState.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          ),
      },
      chunks: {
        for (final entry in rawChunks.entries)
          entry.key: BackupChunkMeta.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          ),
      },
      vaultPassphrases: {
        for (final entry in rawPassphrases.entries)
          entry.key: SavedVaultPassphrase.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          ),
      },
      deviceLastBackupMs: {
        for (final entry in rawDevices.entries)
          entry.key: (entry.value as num?)?.toInt() ?? 0,
      },
      extensions: Map<String, dynamic>.from(rawExtensions),
    );
  }
}

class BackupManifestEnvelope {
  const BackupManifestEnvelope({
    required this.format,
    required this.schemaVersion,
    required this.appVersion,
    required this.keyFingerprint,
    required this.vaultId,
    required this.updatedAtMs,
    required this.approxSizeBytes,
    required this.nonce,
    required this.ciphertext,
    required this.tag,
  });

  final String format;
  final int schemaVersion;
  final String appVersion;
  final String keyFingerprint;
  final String? vaultId;
  final int updatedAtMs;
  final int approxSizeBytes;
  final String nonce;
  final String ciphertext;
  final String tag;

  Map<String, dynamic> toJson() => {
        'format': format,
        'schema_version': schemaVersion,
        'app_version': appVersion,
        'key_fingerprint': keyFingerprint,
        'vault_id': vaultId,
        'updated_at': updatedAtMs,
        'approx_size_bytes': approxSizeBytes,
        'nonce': nonce,
        'ciphertext': ciphertext,
        'tag': tag,
      };

  static BackupManifestEnvelope fromJson(Map<String, dynamic> json) =>
      BackupManifestEnvelope(
        format: (json['format'] as String?) ?? '',
        schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 0,
        appVersion: (json['app_version'] as String?) ?? '0.0.0',
        keyFingerprint: (json['key_fingerprint'] as String?) ?? '',
        vaultId: json['vault_id'] as String?,
        updatedAtMs: (json['updated_at'] as num?)?.toInt() ?? 0,
        approxSizeBytes: (json['approx_size_bytes'] as num?)?.toInt() ?? 0,
        nonce: (json['nonce'] as String?) ?? '',
        ciphertext: (json['ciphertext'] as String?) ?? '',
        tag: (json['tag'] as String?) ?? '',
      );
}

enum BackupCompatibility {
  compatible,
  needsMigration,
  unsupportedOlder,
  unsupportedNewer,
}

enum RestoreMismatchReason {
  none,
  differentVault,
  differentAccount,
  incompatibleSchema,
  corrupted,
}

@immutable
class RemoteBackupSummary {
  const RemoteBackupSummary({
    required this.driveFileId,
    required this.modifiedTime,
    required this.envelope,
    required this.compatibility,
    required this.matchesCurrentVault,
  });

  final String driveFileId;
  final DateTime? modifiedTime;
  final BackupManifestEnvelope envelope;
  final BackupCompatibility compatibility;
  final bool matchesCurrentVault;
}

@immutable
class BackupRunResult {
  const BackupRunResult({
    required this.uploadedChunks,
    required this.skippedChunks,
    required this.totalBytes,
    required this.completedAtMs,
    required this.mergedRemoteChanges,
  });

  final int uploadedChunks;
  final int skippedChunks;
  final int totalBytes;
  final int completedAtMs;
  final bool mergedRemoteChanges;
}

@immutable
class RestoreRunResult {
  const RestoreRunResult({
    required this.restoredMessages,
    required this.restoredChats,
    required this.restoredChatSettings,
    required this.restoredProfiles,
    required this.unlockedPurgedVaults,
    required this.mismatchReason,
    this.errorMessage,
  });

  final int restoredMessages;
  final int restoredChats;
  final int restoredChatSettings;
  final int restoredProfiles;
  final int unlockedPurgedVaults;
  final RestoreMismatchReason mismatchReason;
  final String? errorMessage;

  bool get isSuccess => mismatchReason == RestoreMismatchReason.none;
}
