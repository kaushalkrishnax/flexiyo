import 'dart:convert';

const String kP2pFilePrefix = 'FY_P2P_FILE:';
const int kP2pProtocolVersion = 1;
const int kP2pDefaultChunkSize = 65536;
const List<String> kDefaultStunServers = <String>[
  'stun:stun.cloudflare.com:3478',
  'stun:stun.l.google.com:19302',
];

enum P2pSignalType {
  invite,
  offer,
  answer,
  status;

  static P2pSignalType? fromString(String? raw) {
    switch (raw) {
      case 'invite':
        return P2pSignalType.invite;
      case 'offer':
        return P2pSignalType.offer;
      case 'answer':
        return P2pSignalType.answer;
      case 'status':
        return P2pSignalType.status;
      default:
        return null;
    }
  }
}

class P2pFileMetadata {
  const P2pFileMetadata({
    required this.name,
    required this.size,
    required this.mime,
    this.chunkSize = kP2pDefaultChunkSize,
    this.totalChunks = 0,
    this.sha256,
  });

  final String name;
  final int size;
  final String mime;
  final int chunkSize;
  final int totalChunks;
  final String? sha256;

  Map<String, dynamic> toInviteJson() => <String, dynamic>{
        'name': name,
        'size': size,
        'mime': mime,
        'sha256': sha256,
      };

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'size': size,
        'mime': mime,
        'chunkSize': chunkSize,
        'totalChunks': totalChunks,
        'sha256': sha256,
      };

  static P2pFileMetadata? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final size = raw['size'];
    final mime = raw['mime'];
    final chunkSize = raw['chunkSize'];
    final totalChunks = raw['totalChunks'];
    if (name is! String || size is! num) return null;
    final safeChunk = chunkSize is num && chunkSize.toInt() > 0
        ? chunkSize.toInt()
        : kP2pDefaultChunkSize;
    final safeSize = size.toInt() < 0 ? 0 : size.toInt();
    final computedChunks =
        safeSize == 0 ? 0 : (safeSize + safeChunk - 1) ~/ safeChunk;
    final rawSha = raw['sha256'];
    return P2pFileMetadata(
      name: name,
      size: safeSize,
      mime: mime is String && mime.isNotEmpty
          ? mime
          : 'application/octet-stream',
      chunkSize: safeChunk,
      totalChunks: totalChunks is num ? totalChunks.toInt() : computedChunks,
      sha256: rawSha is String && rawSha.isNotEmpty ? rawSha : null,
    );
  }
}

class P2pRtcPayload {
  const P2pRtcPayload({
    required this.sdp,
    required this.sdpType,
    required this.iceComplete,
  });

  final String sdp;
  final String sdpType;
  final bool iceComplete;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'sdp': sdp,
        'sdpType': sdpType,
        'iceComplete': iceComplete,
      };

  static P2pRtcPayload? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final sdp = raw['sdp'];
    final sdpType = raw['sdpType'];
    if (sdp is! String || sdp.isEmpty || sdpType is! String) return null;
    return P2pRtcPayload(
      sdp: sdp,
      sdpType: sdpType,
      iceComplete: raw['iceComplete'] == true,
    );
  }
}

class P2pIceConfig {
  const P2pIceConfig({
    this.stunServers = kDefaultStunServers,
    this.ordered = true,
  });

  final List<String> stunServers;
  final bool ordered;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'stunServers': stunServers,
        'ordered': ordered,
      };

  static P2pIceConfig fromJson(dynamic raw) {
    if (raw is! Map) return const P2pIceConfig();
    final rawStun = raw['stunServers'];
    final servers = <String>[];
    if (rawStun is List) {
      for (final item in rawStun) {
        if (item is String && item.trim().isNotEmpty) {
          servers.add(item.trim());
        }
      }
    }
    return P2pIceConfig(
      stunServers: servers.isEmpty ? kDefaultStunServers : servers,
      ordered: raw['ordered'] is bool ? raw['ordered'] as bool : true,
    );
  }
}

class P2pSignalMessage {
  const P2pSignalMessage({
    this.v = kP2pProtocolVersion,
    required this.type,
    required this.transferId,
    required this.createdAt,
    this.expiresAt,
    this.file,
    this.rtc,
    this.config,
    this.status,
    this.reason,
    this.sha256,
  });

  final int v;
  final P2pSignalType type;
  final String transferId;
  final int createdAt;
  final int? expiresAt;
  final P2pFileMetadata? file;
  final P2pRtcPayload? rtc;
  final P2pIceConfig? config;
  final String? status;
  final String? reason;
  final String? sha256;

  bool isExpiredAt(int nowMs) {
    final exp = expiresAt;
    return exp != null && nowMs > exp;
  }

  bool get isExpired => isExpiredAt(DateTime.now().millisecondsSinceEpoch);

  bool get isRequestBubble =>
      type == P2pSignalType.invite || type == P2pSignalType.offer;

  String get previewLabel {
    final name = file?.name;
    switch (type) {
      case P2pSignalType.invite:
      case P2pSignalType.offer:
        return name != null && name.isNotEmpty
            ? 'Direct file: $name'
            : 'Direct file transfer';
      case P2pSignalType.answer:
        return 'Accepted direct file transfer';
      case P2pSignalType.status:
        if (status == 'completed') return 'Direct file transfer completed';
        if (status == 'declined') return 'Direct file transfer declined';
        if (status == 'cancelled') return 'Direct file transfer cancelled';
        if (status == 'failed') return 'Direct file transfer failed';
        return 'Direct file transfer update';
    }
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'v': v,
      'type': type.name,
      'transferId': transferId,
      'createdAt': createdAt,
    };
    if (expiresAt != null) map['expiresAt'] = expiresAt;
    if (file != null) {
      map['file'] = type == P2pSignalType.invite
          ? file!.toInviteJson()
          : file!.toJson();
    }
    if (rtc != null) map['rtc'] = rtc!.toJson();
    if (config != null) map['config'] = config!.toJson();
    if (status != null) map['status'] = status;
    if (reason != null) map['reason'] = reason;
    if (sha256 != null) map['sha256'] = sha256;
    return map;
  }

  String toEnvelopeString() => '$kP2pFilePrefix${jsonEncode(toJson())}';

  static bool isP2pPayload(String? text) =>
      text != null && text.startsWith(kP2pFilePrefix);

  static P2pSignalMessage? tryParse(String? text) {
    if (text == null || !text.startsWith(kP2pFilePrefix)) return null;
    try {
      final decoded = jsonDecode(text.substring(kP2pFilePrefix.length));
      if (decoded is! Map) return null;
      final type = P2pSignalType.fromString(decoded['type'] as String?);
      final transferId = decoded['transferId'];
      final createdAt = decoded['createdAt'];
      if (type == null || transferId is! String || transferId.isEmpty) {
        return null;
      }
      final rawExp = decoded['expiresAt'];
      return P2pSignalMessage(
        v: decoded['v'] is num
            ? (decoded['v'] as num).toInt()
            : kP2pProtocolVersion,
        type: type,
        transferId: transferId,
        createdAt: createdAt is num
            ? createdAt.toInt()
            : DateTime.now().millisecondsSinceEpoch,
        expiresAt: rawExp is num ? rawExp.toInt() : null,
        file: P2pFileMetadata.fromJson(decoded['file']),
        rtc: P2pRtcPayload.fromJson(decoded['rtc']),
        config: decoded['config'] != null
            ? P2pIceConfig.fromJson(decoded['config'])
            : null,
        status: decoded['status'] as String?,
        reason: decoded['reason'] as String?,
        sha256: decoded['sha256'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  static P2pSignalMessage createInvite({
    required String transferId,
    required P2pFileMetadata file,
    int? nowMs,
  }) {
    final created = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return P2pSignalMessage(
      type: P2pSignalType.invite,
      transferId: transferId,
      createdAt: created,
      file: file,
    );
  }

  static P2pSignalMessage createOffer({
    required String transferId,
    required P2pFileMetadata file,
    required P2pRtcPayload rtc,
    P2pIceConfig config = const P2pIceConfig(),
    int? ttlMs,
    int? nowMs,
  }) {
    final created = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return P2pSignalMessage(
      type: P2pSignalType.offer,
      transferId: transferId,
      createdAt: created,
      expiresAt: ttlMs != null ? created + ttlMs : null,
      file: file,
      rtc: rtc,
      config: config,
    );
  }

  static P2pSignalMessage createAnswer({
    required String transferId,
    required P2pRtcPayload rtc,
    int? nowMs,
  }) {
    return P2pSignalMessage(
      type: P2pSignalType.answer,
      transferId: transferId,
      createdAt: nowMs ?? DateTime.now().millisecondsSinceEpoch,
      rtc: rtc,
    );
  }

  static P2pSignalMessage createStatus({
    required String transferId,
    required String status,
    String? reason,
    String? sha256,
    int? nowMs,
  }) {
    return P2pSignalMessage(
      type: P2pSignalType.status,
      transferId: transferId,
      createdAt: nowMs ?? DateTime.now().millisecondsSinceEpoch,
      status: status,
      reason: reason,
      sha256: sha256,
    );
  }
}
