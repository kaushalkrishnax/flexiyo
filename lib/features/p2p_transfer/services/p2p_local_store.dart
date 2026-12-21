import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class P2pPendingFileRecord {
  const P2pPendingFileRecord({
    required this.transferId,
    required this.messageId,
    required this.chatId,
    required this.filePath,
    required this.fileName,
    required this.fileSize,
    required this.mime,
    this.expiresAt,
  });

  final String transferId;
  final String messageId;
  final String chatId;
  final String filePath;
  final String fileName;
  final int fileSize;
  final String mime;
  final int? expiresAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'transferId': transferId,
        'messageId': messageId,
        'chatId': chatId,
        'filePath': filePath,
        'fileName': fileName,
        'fileSize': fileSize,
        'mime': mime,
        if (expiresAt != null) 'expiresAt': expiresAt,
      };

  static P2pPendingFileRecord? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final transferId = raw['transferId'];
    final messageId = raw['messageId'];
    final chatId = raw['chatId'];
    final filePath = raw['filePath'];
    final fileName = raw['fileName'];
    final fileSize = raw['fileSize'];
    final mime = raw['mime'];
    final expiresAt = raw['expiresAt'];
    if (transferId is! String ||
        messageId is! String ||
        chatId is! String ||
        filePath is! String ||
        fileName is! String ||
        fileSize is! num) {
      return null;
    }
    return P2pPendingFileRecord(
      transferId: transferId,
      messageId: messageId,
      chatId: chatId,
      filePath: filePath,
      fileName: fileName,
      fileSize: fileSize.toInt(),
      mime: mime is String && mime.isNotEmpty
          ? mime
          : 'application/octet-stream',
      expiresAt: expiresAt is num ? expiresAt.toInt() : null,
    );
  }
}

class P2pLocalStore {
  P2pLocalStore._();
  static final P2pLocalStore instance = P2pLocalStore._();

  static const String _pendingFilesKey = 'flexiyo.p2p.pending_files';
  static const String _receivedFilesKey = 'flexiyo.p2p.received_files';
  static const String _autoAcceptHistoryKey = 'flexiyo.p2p.auto_accept_log';

  Future<void> savePendingFile(P2pPendingFileRecord record) async {
    final map = await _readMap(_pendingFilesKey);
    map[record.transferId] = record.toJson();
    await _writeMap(_pendingFilesKey, map);
  }

  Future<P2pPendingFileRecord?> getPendingFile(String transferId) async {
    final map = await _readMap(_pendingFilesKey);
    return P2pPendingFileRecord.fromJson(map[transferId]);
  }

  Future<void> removePendingFile(String transferId) async {
    final map = await _readMap(_pendingFilesKey);
    if (map.remove(transferId) != null) {
      await _writeMap(_pendingFilesKey, map);
    }
  }

  Future<void> saveReceivedFilePath(String transferId, String path) async {
    final map = await _readMap(_receivedFilesKey);
    map[transferId] = path;
    await _writeMap(_receivedFilesKey, map);
  }

  Future<String?> getReceivedFilePath(String transferId) async {
    final map = await _readMap(_receivedFilesKey);
    final value = map[transferId];
    return value is String && value.isNotEmpty ? value : null;
  }

  Future<List<int>> getAutoAcceptTimestamps() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_autoAcceptHistoryKey) ?? const <String>[];
    return raw.map(int.tryParse).whereType<int>().toList();
  }

  Future<void> recordAutoAcceptTimestamp(int nowMs) async {
    final prefs = await SharedPreferences.getInstance();
    final cutoff = nowMs - 86400000;
    final list = (await getAutoAcceptTimestamps())
        .where((ts) => ts >= cutoff)
        .toList()
      ..add(nowMs);
    await prefs.setStringList(
      _autoAcceptHistoryKey,
      list.map((ts) => ts.toString()).toList(),
    );
  }

  Future<Map<String, dynamic>> _readMap(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _writeMap(String key, Map<String, dynamic> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(map));
  }
}
