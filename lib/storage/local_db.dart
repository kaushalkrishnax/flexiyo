import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

class LocalDb {
  LocalDb._();

  static final LocalDb instance = LocalDb._();

  Database? _db;

  // Overrides the on disk path so tests can run against a temp database.
  @visibleForTesting
  String? debugDatabasePath;

  // Closes the cached handle so tests can reopen a different database.
  @visibleForTesting
  Future<void> resetForTesting() async {
    final database = _db;
    _db = null;
    if (database != null) await database.close();
  }

  Future<Database> get db async {
    final current = _db;
    if (current != null) return current;

    final String path;
    final overridePath = debugDatabasePath;
    if (overridePath != null) {
      path = overridePath;
    } else if (kIsWeb) {
      databaseFactory = databaseFactoryFfiWeb;
      path = 'flexiyo.db';
    } else {
      final directory = await getApplicationDocumentsDirectory();
      path = p.join(directory.path, 'flexiyo.db');
    }

    final database = await openDatabase(
      path,
      version: 19,
      onCreate: _createSchema,
      onUpgrade: _onUpgrade,
    );

    _db = database;
    return database;
  }

  Future<void> initialize() async {
    await db;
  }

  Future<void> _createSchema(Database database, int version) async {
    await database.execute('''
      CREATE TABLE messages (
        id TEXT PRIMARY KEY,
        chat_id TEXT NOT NULL,
        sender_id TEXT NOT NULL,
        sender_device_id INTEGER,
        encrypted_payload TEXT,
        encryption_version INTEGER NOT NULL DEFAULT 2,
        nonce TEXT,
        auth_tag TEXT,
        key_epoch INTEGER,
        decrypted_text TEXT,
        message_type TEXT NOT NULL DEFAULT 'signal',
        version INTEGER NOT NULL DEFAULT 1,
        is_unsent INTEGER NOT NULL DEFAULT 0,
        is_locally_deleted INTEGER NOT NULL DEFAULT 0,
        is_edited INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        expires_at INTEGER,
        edited_at INTEGER,
        status TEXT NOT NULL DEFAULT 'sent',
        reply_to_id TEXT,
        reaction TEXT,
        read_at INTEGER,
        effect_id TEXT,
        is_forwarded INTEGER NOT NULL DEFAULT 0,
        is_pinned INTEGER NOT NULL DEFAULT 0
      );
    ''');

    await database.execute('''
      CREATE TABLE chats (
        id TEXT PRIMARY KEY,
        other_profile_id TEXT NOT NULL,
        other_username TEXT NOT NULL,
        other_name TEXT,
        other_avatar_url TEXT,
        disappearing_timer INTEGER NOT NULL DEFAULT 0,
        last_message_at INTEGER,
        last_message_preview TEXT,
        unread_count INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      );
    ''');

    await database.execute('''
      CREATE TABLE chat_settings (
        id TEXT PRIMARY KEY,
        chat_id TEXT NOT NULL,
        is_restricted INTEGER NOT NULL DEFAULT 0,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        is_muted INTEGER NOT NULL DEFAULT 0,
        is_pinned INTEGER NOT NULL DEFAULT 0
      );
    ''');
    await database.execute(
      'CREATE UNIQUE INDEX idx_chat_settings_chat ON chat_settings(chat_id);',
    );
    await _createUserProfilesTable(database);
  }

  Future<void> _createUserProfilesTable(Database database) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS user_profiles (
        id TEXT PRIMARY KEY,
        user_id TEXT,
        username TEXT NOT NULL,
        name TEXT,
        pronouns TEXT,
        bio_work TEXT,
        bio_text TEXT,
        bio_links TEXT,
        avatar_url TEXT,
        banner_url TEXT,
        followers_count INTEGER NOT NULL DEFAULT 0,
        following_count INTEGER NOT NULL DEFAULT 0,
        mates_count INTEGER NOT NULL DEFAULT 0,
        is_following INTEGER NOT NULL DEFAULT 0,
        is_followed_by INTEGER NOT NULL DEFAULT 0,
        based_in TEXT,
        profile_number INTEGER NOT NULL DEFAULT 1,
        profile_type TEXT NOT NULL DEFAULT 'user',
        is_private INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER,
        updated_at INTEGER
      );
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_user_profiles_user_id ON user_profiles(user_id, profile_number);',
    );
  }

  Future<void> _onUpgrade(
      Database database, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      try {
        await database.execute(
          'ALTER TABLE messages ADD COLUMN decrypted_text TEXT;',
        );
      } catch (_) {
        // Column may already exist
      }
    }
    if (oldVersion < 3) {
      try {
        await database.execute(
          'ALTER TABLE chats ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0;',
        );
      } catch (_) {}
      try {
        await database.execute(
          'ALTER TABLE chats ADD COLUMN is_muted INTEGER NOT NULL DEFAULT 0;',
        );
      } catch (_) {}
      try {
        await database.execute(
          'ALTER TABLE chats ADD COLUMN is_restricted INTEGER NOT NULL DEFAULT 0;',
        );
      } catch (_) {}
    }
    if (oldVersion < 4) {
      try {
        await database.execute(
          'ALTER TABLE messages ADD COLUMN reaction TEXT;',
        );
      } catch (_) {}
    }
    if (oldVersion < 5) {
      // Migrate flags to chat_settings and rebuild chats table for older SQLite engines.
      await database.execute('''
        CREATE TABLE IF NOT EXISTS chat_settings (
          id TEXT PRIMARY KEY,
          chat_id TEXT NOT NULL,
          is_restricted INTEGER NOT NULL DEFAULT 0,
          is_deleted INTEGER NOT NULL DEFAULT 0,
          is_muted INTEGER NOT NULL DEFAULT 0,
          is_pinned INTEGER NOT NULL DEFAULT 0
        );
      ''');
      try {
        await database.execute('''
          INSERT OR IGNORE INTO chat_settings (id, chat_id, is_restricted, is_muted, is_pinned)
          SELECT chat_id, chat_id, is_restricted, is_muted, is_pinned
          FROM chats;
        ''');
        await database.execute(
          'CREATE UNIQUE INDEX IF NOT EXISTS idx_chat_settings_chat ON chat_settings(chat_id);',
        );
        await database.execute('ALTER TABLE chats RENAME TO chats_old;');
        await database.execute('''
          CREATE TABLE chats (
            id TEXT PRIMARY KEY,
            other_user_id TEXT NOT NULL,
            other_username TEXT NOT NULL,
            disappearing_timer INTEGER NOT NULL DEFAULT 0,
            last_message_at INTEGER,
            last_message_preview TEXT,
            unread_count INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL
          );
        ''');
        await database.execute('''
          INSERT INTO chats
            (id, other_user_id, other_username, disappearing_timer, last_message_at,
             last_message_preview, unread_count, created_at)
          SELECT id, other_user_id, other_username, disappearing_timer, last_message_at,
             last_message_preview, unread_count, created_at
          FROM chats_old;
        ''');
        await database.execute('DROP TABLE chats_old;');
      } catch (_) {
        // Fresh installs or old upgrades already on the new layout.
      }
    }
    if (oldVersion < 6) {
      try {
        await database.execute(
          'ALTER TABLE messages ADD COLUMN read_at INTEGER;',
        );
      } catch (_) {}
    }
    if (oldVersion < 7) {
      await database.delete('messages', where: 'is_unsent = 1');
      await database.update(
        'chats',
        {'last_message_preview': null},
        where: 'last_message_preview = ?',
        whereArgs: ['Message unsent'],
      );
    }
    if (oldVersion < 8) {
      try {
        await database.execute(
          'ALTER TABLE messages ADD COLUMN sender_device_id INTEGER;',
        );
      } catch (_) {}
    }
    if (oldVersion < 9) {
      for (final statement in [
        'ALTER TABLE messages ADD COLUMN encryption_version INTEGER NOT NULL DEFAULT 1;',
        'ALTER TABLE messages ADD COLUMN nonce TEXT;',
        'ALTER TABLE messages ADD COLUMN auth_tag TEXT;',
        'ALTER TABLE messages ADD COLUMN key_epoch INTEGER;',
      ]) {
        try {
          await database.execute(statement);
        } catch (_) {}
      }
    }
    if (oldVersion < 10) {
      await database.execute('DROP TABLE IF EXISTS signal_sessions;');
      await database.delete('messages', where: 'encryption_version != 2');
    }
    if (oldVersion < 11) {
      try {
        await database
            .execute('ALTER TABLE messages ADD COLUMN effect_id TEXT;');
      } catch (_) {}
    }
    if (oldVersion < 12) {
      await _createUserProfilesTable(database);
    }
    if (oldVersion < 13) {
      await database.execute('DROP TABLE IF EXISTS user_profiles;');
      await _createUserProfilesTable(database);
    }
    if (oldVersion < 15) {
      Future<bool> hasTable(String name) async {
        final rs = await database.rawQuery(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1",
          [name],
        );
        return rs.isNotEmpty;
      }

      Future<bool> hasColumn(String table, String col) async {
        final rs = await database.rawQuery('PRAGMA table_info($table)');
        return rs.any((row) => row['name'] == col);
      }

      if (await hasTable('conversations') && !await hasTable('chats')) {
        await database.execute('ALTER TABLE conversations RENAME TO chats;');
      }
      if (await hasTable('conversation_settings') &&
          !await hasTable('chat_settings')) {
        await database.execute(
          'ALTER TABLE conversation_settings RENAME TO chat_settings;',
        );
      }
      if (await hasTable('messages') &&
          await hasColumn('messages', 'conversation_id') &&
          !await hasColumn('messages', 'chat_id')) {
        await database.execute(
          'ALTER TABLE messages RENAME COLUMN conversation_id TO chat_id;',
        );
      }
      if (await hasTable('chat_settings') &&
          await hasColumn('chat_settings', 'conversation_id') &&
          !await hasColumn('chat_settings', 'chat_id')) {
        await database.execute(
          'ALTER TABLE chat_settings RENAME COLUMN conversation_id TO chat_id;',
        );
      }

      await database.execute('''
        CREATE TABLE IF NOT EXISTS chats (
          id TEXT PRIMARY KEY,
          other_user_id TEXT NOT NULL,
          other_username TEXT NOT NULL,
          disappearing_timer INTEGER NOT NULL DEFAULT 0,
          last_message_at INTEGER,
          last_message_preview TEXT,
          unread_count INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL
        );
      ''');
      await database.execute('''
        CREATE TABLE IF NOT EXISTS chat_settings (
          id TEXT PRIMARY KEY,
          chat_id TEXT NOT NULL,
          is_restricted INTEGER NOT NULL DEFAULT 0,
          is_deleted INTEGER NOT NULL DEFAULT 0,
          is_muted INTEGER NOT NULL DEFAULT 0,
          is_pinned INTEGER NOT NULL DEFAULT 0
        );
      ''');
      await database.execute(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_chat_settings_chat ON chat_settings(chat_id);',
      );
    }
    if (oldVersion < 16) {
      final tableRows = await database.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'chats' LIMIT 1",
      );
      if (tableRows.isNotEmpty) {
        final colRows = await database.rawQuery('PRAGMA table_info(chats)');
        final hasOtherUserId =
            colRows.any((row) => row['name'] == 'other_user_id');
        final hasOtherProfileId =
            colRows.any((row) => row['name'] == 'other_profile_id');
        if (hasOtherUserId && !hasOtherProfileId) {
          await database.execute(
            'ALTER TABLE chats RENAME COLUMN other_user_id TO other_profile_id;',
          );
        }
      }
    }
    if (oldVersion < 17) {
      final colRows = await database.rawQuery('PRAGMA table_info(chats)');
      if (!colRows.any((row) => row['name'] == 'other_name')) {
        await database.execute('ALTER TABLE chats ADD COLUMN other_name TEXT;');
      }
      if (!colRows.any((row) => row['name'] == 'other_avatar_url')) {
        await database.execute(
          'ALTER TABLE chats ADD COLUMN other_avatar_url TEXT;',
        );
      }
    }
    if (oldVersion < 18) {
      final colRows =
          await database.rawQuery('PRAGMA table_info(user_profiles)');
      if (!colRows.any((row) => row['name'] == 'profile_type')) {
        await database.execute(
          "ALTER TABLE user_profiles ADD COLUMN profile_type TEXT NOT NULL DEFAULT 'user';",
        );
      }
      if (!colRows.any((row) => row['name'] == 'is_private')) {
        await database.execute(
          'ALTER TABLE user_profiles ADD COLUMN is_private INTEGER NOT NULL DEFAULT 0;',
        );
      }
    }
    if (oldVersion < 19) {
      final colRows = await database.rawQuery('PRAGMA table_info(messages)');
      if (!colRows.any((row) => row['name'] == 'is_forwarded')) {
        await database.execute(
          'ALTER TABLE messages ADD COLUMN is_forwarded INTEGER NOT NULL DEFAULT 0;',
        );
      }
      if (!colRows.any((row) => row['name'] == 'is_pinned')) {
        await database.execute(
          'ALTER TABLE messages ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0;',
        );
      }
    }
  }

  Future<void> upsertMessage(Map<String, dynamic> row) async {
    final database = await db;
    final id = row['id'];
    if (id is String && id.isNotEmpty) {
      final existing = await database.query(
        'messages',
        columns: ['is_locally_deleted'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (existing.isNotEmpty &&
          (existing.first['is_locally_deleted'] as int? ?? 0) == 1) {
        return;
      }
    }
    await database.insert(
      'messages',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Set<String>> getLocallyDeletedMessageIds(List<String> ids) async {
    if (ids.isEmpty) return const {};
    final database = await db;
    final placeholders = List.filled(ids.length, '?').join(', ');
    final rows = await database.query(
      'messages',
      columns: ['id'],
      where: 'id IN ($placeholders) AND is_locally_deleted = 1',
      whereArgs: ids,
    );
    return {for (final row in rows) row['id'] as String};
  }

  Future<List<Map<String, dynamic>>> getMessages(
    String chatId, {
    int limit = 10,
    String? beforeMessageId,
    int? beforeCreatedAt,
  }) async {
    final database = await db;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var where = 'chat_id = ? AND is_locally_deleted = 0 AND is_unsent = 0 '
        "AND message_type != 'system' "
        'AND (expires_at IS NULL OR expires_at > ?)';
    final args = <Object?>[chatId, nowMs];

    if (beforeMessageId != null) {
      final cursor = await database.query(
        'messages',
        columns: ['created_at', 'id'],
        where: 'chat_id = ? AND id = ?',
        whereArgs: [chatId, beforeMessageId],
        limit: 1,
      );
      if (cursor.isEmpty) return [];
      final createdAt = cursor.first['created_at'] as int;
      where += ' AND (created_at < ? OR (created_at = ? AND id < ?))';
      args.addAll([createdAt, createdAt, beforeMessageId]);
    } else if (beforeCreatedAt != null) {
      where += ' AND created_at < ?';
      args.add(beforeCreatedAt);
    }

    return database.query(
      'messages',
      where: where,
      whereArgs: args,
      orderBy: 'created_at DESC, id DESC',
      limit: limit,
    );
  }

  Future<void> markLocallyDeleted(String messageId) async {
    final database = await db;
    await database.update(
      'messages',
      {
        'is_locally_deleted': 1,
        'encrypted_payload': null,
        'decrypted_text': null,
      },
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  Future<void> deleteMessage(String messageId) async {
    final database = await db;
    await database.delete('messages', where: 'id = ?', whereArgs: [messageId]);
  }

  // Removes messages whose read based disappearing timer has elapsed.
  Future<void> purgeExpiredMessages(String chatId) async {
    final database = await db;
    await database.delete(
      'messages',
      where: 'chat_id = ? AND expires_at IS NOT NULL AND expires_at <= ?',
      whereArgs: [chatId, DateTime.now().millisecondsSinceEpoch],
    );
  }

  Future<void> clearMessageExpiries(String chatId) async {
    final database = await db;
    await database.update(
      'messages',
      {'expires_at': null},
      where: 'chat_id = ?',
      whereArgs: [chatId],
    );
  }

  Future<void> updateMessageEdited(
    String messageId, {
    required String encryptedPayload,
    required int version,
    required int editedAt,
  }) async {
    final database = await db;
    await database.update(
      'messages',
      {
        'encrypted_payload': encryptedPayload,
        'version': version,
        'edited_at': editedAt,
        'is_edited': 1,
      },
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  Future<void> updateMessageReaction(String messageId, String? reaction) async {
    final database = await db;
    await database.update(
      'messages',
      {'reaction': reaction},
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  Future<Set<String>> getDecryptedMessageIds(List<String> ids) async {
    if (ids.isEmpty) return const {};
    final database = await db;
    final placeholders = List.filled(ids.length, '?').join(', ');
    final rows = await database.query(
      'messages',
      columns: ['id'],
      where: 'id IN ($placeholders) AND decrypted_text IS NOT NULL',
      whereArgs: ids,
    );
    return {for (final row in rows) row['id'] as String};
  }

  Future<void> upsertChat(Map<String, dynamic> row) async {
    final database = await db;
    await database.insert(
      'chats',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteChat(String chatId) async {
    final database = await db;
    await database.delete(
      'chats',
      where: 'id = ?',
      whereArgs: [chatId],
    );
  }

  Future<void> deleteStaleChats(Set<String> keepChatIds) async {
    final database = await db;
    if (keepChatIds.isEmpty) {
      await database.transaction((txn) async {
        await txn.delete('messages');
        await txn.delete('chats');
      });
      return;
    }
    final placeholders = List.filled(keepChatIds.length, '?').join(', ');
    final args = keepChatIds.toList();
    await database.transaction((txn) async {
      await txn.delete(
        'messages',
        where: 'chat_id NOT IN ($placeholders)',
        whereArgs: args,
      );
      await txn.delete(
        'chats',
        where: 'id NOT IN ($placeholders)',
        whereArgs: args,
      );
    });
  }

  // Removes every trace of a chat from the device and returns the affected message ids so callers can also purge plaintext caches. The re seeds never resurrect the chat.
  Future<List<String>> deleteChatData(String chatId) async {
    final database = await db;
    final messageIds = (await database.query(
      'messages',
      columns: ['id'],
      where: 'chat_id = ?',
      whereArgs: [chatId],
    ))
        .map((row) => row['id'] as String)
        .toList();

    await database.transaction((txn) async {
      await txn.delete(
        'messages',
        where: 'chat_id = ?',
        whereArgs: [chatId],
      );
      await txn.delete(
        'chats',
        where: 'id = ?',
        whereArgs: [chatId],
      );
    });
    return messageIds;
  }

  // Rows without any flag set are dropped so the table stays small.
  Future<void> applyChatState(
    String chatId, {
    bool? isRestricted,
    bool? isDeleted,
    bool? isMuted,
    bool? isPinned,
  }) async {
    final database = await db;
    final existing = await database.query(
      'chat_settings',
      where: 'chat_id = ?',
      whereArgs: [chatId],
      limit: 1,
    );

    bool flag(String key) =>
        existing.isNotEmpty && (existing.first[key] as int? ?? 0) == 1;

    final row = {
      'id': chatId,
      'chat_id': chatId,
      'is_restricted': (isRestricted ?? flag('is_restricted')) ? 1 : 0,
      'is_deleted': (isDeleted ?? flag('is_deleted')) ? 1 : 0,
      'is_muted': (isMuted ?? flag('is_muted')) ? 1 : 0,
      'is_pinned': (isPinned ?? flag('is_pinned')) ? 1 : 0,
    };

    if (row['is_restricted'] == 0 &&
        row['is_deleted'] == 0 &&
        row['is_muted'] == 0 &&
        row['is_pinned'] == 0) {
      await database.delete(
        'chat_settings',
        where: 'chat_id = ?',
        whereArgs: [chatId],
      );
      return;
    }

    await database.insert(
      'chat_settings',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, Map<String, dynamic>>> getChatStates() async {
    final database = await db;
    final rows = await database.query('chat_settings');
    return {
      for (final row in rows) row['chat_id'] as String: row,
    };
  }

  // rows are filtered out.
  Future<Map<String, dynamic>?> getChat(String chatId) async {
    final database = await db;
    final rows = await database.query(
      'chats',
      where: 'id = ?',
      whereArgs: [chatId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Map<String, dynamic>>> getAllChats() async {
    final database = await db;
    return database.rawQuery('''
      SELECT c.*
      FROM chats c
      LEFT JOIN chat_settings cs ON cs.chat_id = c.id
      WHERE COALESCE(cs.is_deleted, 0) = 0
        AND COALESCE(cs.is_restricted, 0) = 0
      ORDER BY COALESCE(cs.is_pinned, 0) DESC, c.last_message_at DESC NULLS LAST, c.created_at DESC
    ''');
  }

  Future<List<Map<String, dynamic>>> getRestrictedChats() async {
    final database = await db;
    return database.rawQuery('''
      SELECT c.*
      FROM chats c
      JOIN chat_settings cs ON cs.chat_id = c.id
      WHERE cs.is_restricted = 1 AND cs.is_deleted = 0
      ORDER BY c.last_message_at DESC NULLS LAST, c.created_at DESC
    ''');
  }

  Future<List<Map<String, dynamic>>> getBlockedChats() async {
    final database = await db;
    return database.rawQuery('''
      SELECT c.*
      FROM chats c
      JOIN chat_settings cs ON cs.chat_id = c.id
      ORDER BY c.last_message_at DESC NULLS LAST, c.created_at DESC
    ''');
  }

  Future<void> updateChatPreview(
    String chatId, {
    required String preview,
    required int lastMessageAt,
    int unreadDelta = 0,
  }) async {
    final database = await db;
    final existing = await database.query(
      'chats',
      where: 'id = ?',
      whereArgs: [chatId],
      limit: 1,
    );
    if (existing.isEmpty) return;

    final currentUnread = (existing.first['unread_count'] as int?) ?? 0;
    final newUnread = (currentUnread + unreadDelta).clamp(0, 9999);

    await database.update(
      'chats',
      {
        'last_message_preview': preview,
        'last_message_at': lastMessageAt,
        'unread_count': newUnread,
      },
      where: 'id = ?',
      whereArgs: [chatId],
    );
  }

  Future<void> clearUnreadCount(String chatId) async {
    final database = await db;
    await database.update(
      'chats',
      {'unread_count': 0},
      where: 'id = ?',
      whereArgs: [chatId],
    );
  }

  Future<void> upsertUserProfile(Map<String, dynamic> row) async {
    final database = await db;
    await database.insert(
      'user_profiles',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> upsertUserProfiles(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    final database = await db;
    await database.transaction((txn) async {
      for (final row in rows) {
        await txn.insert(
          'user_profiles',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<Map<String, dynamic>?> getUserProfile(String idOrUsername) async {
    final database = await db;
    final rows = await database.query(
      'user_profiles',
      where: 'id = ? OR username = ? COLLATE NOCASE',
      whereArgs: [idOrUsername, idOrUsername],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Map<String, dynamic>>> getOwnUserProfiles(String userId) async {
    final database = await db;
    return database.query(
      'user_profiles',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'profile_number ASC',
    );
  }

  Future<void> clearAllUserData() async {
    final database = await db;
    await database.transaction((txn) async {
      await txn.delete('messages');
      await txn.delete('chats');
      await txn.delete('chat_settings');
      await txn.delete('user_profiles');
    });
  }

  Future<List<Map<String, dynamic>>> getAllMessagesForBackup() async {
    final database = await db;
    return database.query('messages', orderBy: 'created_at ASC, id ASC');
  }

  Future<List<Map<String, dynamic>>> getAllChatsForBackup() async {
    final database = await db;
    return database.query('chats', orderBy: 'created_at ASC, id ASC');
  }

  Future<List<Map<String, dynamic>>> getAllChatSettingsForBackup() async {
    final database = await db;
    return database.query('chat_settings', orderBy: 'chat_id ASC');
  }

  Future<List<Map<String, dynamic>>> getAllUserProfilesForBackup() async {
    final database = await db;
    return database.query('user_profiles', orderBy: 'id ASC');
  }

  Future<int> mergeUserProfiles(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    final database = await db;
    var count = 0;
    await database.transaction((txn) async {
      for (final row in rows) {
        final id = row['id'];
        if (id is! String || id.isEmpty) continue;
        final existing = await txn.query(
          'user_profiles',
          columns: ['updated_at'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          final localUpdated =
              (existing.first['updated_at'] as num?)?.toInt() ?? 0;
          final remoteUpdated = (row['updated_at'] as num?)?.toInt() ?? 0;
          if (localUpdated > remoteUpdated) continue;
        }
        await txn.insert(
          'user_profiles',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        count += 1;
      }
    });
    return count;
  }

  Future<int> mergeChats(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    final database = await db;
    var count = 0;
    await database.transaction((txn) async {
      for (final row in rows) {
        final id = row['id'];
        if (id is! String || id.isEmpty) continue;
        final existing = await txn.query(
          'chats',
          columns: ['last_message_at'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          final localLast =
              (existing.first['last_message_at'] as num?)?.toInt() ?? 0;
          final remoteLast = (row['last_message_at'] as num?)?.toInt() ?? 0;
          if (localLast > remoteLast) continue;
        }
        await txn.insert(
          'chats',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        count += 1;
      }
    });
    return count;
  }

  Future<int> mergeChatSettings(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    final database = await db;
    var count = 0;
    await database.transaction((txn) async {
      for (final row in rows) {
        final chatId = row['chat_id'];
        if (chatId is! String || chatId.isEmpty) continue;
        await txn.insert(
          'chat_settings',
          row,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        count += 1;
      }
    });
    return count;
  }

  Future<int> mergeMessages(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    final database = await db;
    var count = 0;
    await database.transaction((txn) async {
      for (final row in rows) {
        final id = row['id'];
        if (id is! String || id.isEmpty) continue;
        final existing = await txn.query(
          'messages',
          columns: [
            'is_locally_deleted',
            'version',
            'edited_at',
            'decrypted_text'
          ],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          final localDeleted =
              (existing.first['is_locally_deleted'] as int? ?? 0) == 1;
          if (localDeleted) continue;
          final localVersion =
              (existing.first['version'] as num?)?.toInt() ?? 1;
          final remoteVersion = (row['version'] as num?)?.toInt() ?? 1;
          final localEdited =
              (existing.first['edited_at'] as num?)?.toInt() ?? 0;
          final remoteEdited = (row['edited_at'] as num?)?.toInt() ?? 0;
          final localHasText = existing.first['decrypted_text'] != null;
          final remoteHasText = row['decrypted_text'] != null;
          final localIsNewer = localVersion > remoteVersion ||
              (localVersion == remoteVersion && localEdited > remoteEdited);
          if (localIsNewer && (localHasText || !remoteHasText)) continue;
        }
        await txn.insert(
          'messages',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        count += 1;
      }
    });
    return count;
  }
}
