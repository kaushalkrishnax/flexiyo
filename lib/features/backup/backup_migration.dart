import 'package:flexiyo/features/backup/backup_models.dart';

typedef ManifestMigrationStep = Map<String, dynamic> Function(
  Map<String, dynamic> manifestJson,
);

typedef RecordMigrationStep = Map<String, dynamic> Function(
  String collection,
  Map<String, dynamic> record,
);

class BackupMigrationPipeline {
  BackupMigrationPipeline._();

  static final Map<int, ManifestMigrationStep> _manifestSteps = {};
  static final Map<int, RecordMigrationStep> _recordSteps = {};

  static int get minimumSupportedVersion {
    final lookbackMin = currentBackupSchemaVersion - backupVersionLookback;
    final bounded = lookbackMin < minSupportedBackupSchemaVersion
        ? minSupportedBackupSchemaVersion
        : lookbackMin;
    return bounded;
  }

  static BackupCompatibility checkCompatibility(int schemaVersion) {
    if (schemaVersion <= 0 || schemaVersion < minimumSupportedVersion) {
      return BackupCompatibility.unsupportedOlder;
    }
    if (schemaVersion > currentBackupSchemaVersion) {
      return BackupCompatibility.unsupportedNewer;
    }
    if (schemaVersion < currentBackupSchemaVersion) {
      return BackupCompatibility.needsMigration;
    }
    return BackupCompatibility.compatible;
  }

  static BackupManifestPayload migrateManifest(
    Map<String, dynamic> rawManifestJson,
  ) {
    var version = (rawManifestJson['schema_version'] as num?)?.toInt() ?? 1;
    final compatibility = checkCompatibility(version);
    if (compatibility == BackupCompatibility.unsupportedOlder ||
        compatibility == BackupCompatibility.unsupportedNewer) {
      throw FormatException(
        'Backup schema v$version is not supported by this app version.',
      );
    }

    var current = Map<String, dynamic>.from(rawManifestJson);
    while (version < currentBackupSchemaVersion) {
      final step = _manifestSteps[version];
      if (step != null) {
        current = step(current);
      }
      version += 1;
      current['schema_version'] = version;
    }

    final collections =
        Map<String, dynamic>.from(current['collections'] as Map? ?? const {});
    for (final name in BackupCollections.all) {
      collections.putIfAbsent(
        name,
        () => BackupCollectionState.empty(
          reserved: name == BackupCollections.flicks ||
              name == BackupCollections.mediaBlobs,
        ).toJson(),
      );
    }
    current['collections'] = collections;

    return BackupManifestPayload.fromJson(current);
  }

  static List<Map<String, dynamic>> migrateRecords({
    required String collection,
    required int fromSchemaVersion,
    required List<Map<String, dynamic>> records,
  }) {
    final result = <Map<String, dynamic>>[];
    for (final raw in records) {
      var version = fromSchemaVersion;
      var record = Map<String, dynamic>.from(raw);
      while (version < currentBackupSchemaVersion) {
        final step = _recordSteps[version];
        if (step != null) {
          record = step(collection, record);
        }
        version += 1;
      }
      result.add(normalizeRecord(collection, record));
    }
    return result;
  }

  static Map<String, dynamic> normalizeRecord(
    String collection,
    Map<String, dynamic> record,
  ) {
    final copy = Map<String, dynamic>.from(record);
    if (collection == BackupCollections.messages) {
      copy.putIfAbsent('encryption_version', () => 2);
      copy.putIfAbsent('message_type', () => 'signal');
      copy.putIfAbsent('version', () => 1);
      copy.putIfAbsent('is_unsent', () => 0);
      copy.putIfAbsent('is_locally_deleted', () => 0);
      copy.putIfAbsent('is_edited', () => 0);
      copy.putIfAbsent('status', () => 'sent');
      copy.putIfAbsent('is_forwarded', () => 0);
      copy.putIfAbsent('is_pinned', () => 0);
    } else if (collection == BackupCollections.chats) {
      copy.putIfAbsent('disappearing_timer', () => 0);
      copy.putIfAbsent('unread_count', () => 0);
    } else if (collection == BackupCollections.chatSettings) {
      copy.putIfAbsent('is_restricted', () => 0);
      copy.putIfAbsent('is_deleted', () => 0);
      copy.putIfAbsent('is_muted', () => 0);
      copy.putIfAbsent('is_pinned', () => 0);
    } else if (collection == BackupCollections.userProfiles) {
      copy.putIfAbsent('followers_count', () => 0);
      copy.putIfAbsent('following_count', () => 0);
      copy.putIfAbsent('mates_count', () => 0);
      copy.putIfAbsent('is_following', () => 0);
      copy.putIfAbsent('is_followed_by', () => 0);
      copy.putIfAbsent('profile_number', () => 1);
      copy.putIfAbsent('profile_type', () => 'user');
      copy.putIfAbsent('is_private', () => 0);
    }
    return copy;
  }
}
