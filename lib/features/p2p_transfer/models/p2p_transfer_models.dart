import 'dart:async';

import 'package:flexiyo/features/p2p_transfer/models/p2p_signal_message.dart';
import 'package:flutter/foundation.dart';

enum P2pTransferDirection { send, receive }

enum P2pTransferStatus {
  idle,
  gatheringIce,
  awaitingAccept,
  connecting,
  transferring,
  verifying,
  completed,
  expired,
  failed,
  cancelled,
  declined;

  bool get isActive =>
      this == gatheringIce ||
      this == connecting ||
      this == transferring ||
      this == verifying;

  bool get isTerminal =>
      this == completed ||
      this == expired ||
      this == failed ||
      this == cancelled ||
      this == declined;

  String get label {
    switch (this) {
      case P2pTransferStatus.idle:
        return 'Ready';
      case P2pTransferStatus.gatheringIce:
        return 'Gathering ICE';
      case P2pTransferStatus.awaitingAccept:
        return 'Waiting for peer';
      case P2pTransferStatus.connecting:
        return 'Connecting direct';
      case P2pTransferStatus.transferring:
        return 'Transferring';
      case P2pTransferStatus.verifying:
        return 'Verifying SHA256';
      case P2pTransferStatus.completed:
        return 'Completed';
      case P2pTransferStatus.expired:
        return 'Offer expired';
      case P2pTransferStatus.failed:
        return 'Failed';
      case P2pTransferStatus.cancelled:
        return 'Cancelled';
      case P2pTransferStatus.declined:
        return 'Declined';
    }
  }
}

@immutable
class P2pNetworkTuning {
  const P2pNetworkTuning({
    this.iceGatheringTimeoutSeconds = 8,
    this.chunkSize = kP2pDefaultChunkSize,
    this.ordered = true,
    this.useTurn = false,
    this.turnUrl = '',
    this.turnUsername = '',
    this.turnCredential = '',
    this.offerTtlSeconds = 180,
  });

  final int iceGatheringTimeoutSeconds;
  final int chunkSize;
  final bool ordered;
  final bool useTurn;
  final String turnUrl;
  final String turnUsername;
  final String turnCredential;
  final int offerTtlSeconds;

  bool get hasValidTurn => useTurn && turnUrl.trim().isNotEmpty;

  P2pNetworkTuning copyWith({
    int? iceGatheringTimeoutSeconds,
    int? chunkSize,
    bool? ordered,
    bool? useTurn,
    String? turnUrl,
    String? turnUsername,
    String? turnCredential,
    int? offerTtlSeconds,
  }) {
    return P2pNetworkTuning(
      iceGatheringTimeoutSeconds:
          iceGatheringTimeoutSeconds ?? this.iceGatheringTimeoutSeconds,
      chunkSize: chunkSize ?? this.chunkSize,
      ordered: ordered ?? this.ordered,
      useTurn: useTurn ?? this.useTurn,
      turnUrl: turnUrl ?? this.turnUrl,
      turnUsername: turnUsername ?? this.turnUsername,
      turnCredential: turnCredential ?? this.turnCredential,
      offerTtlSeconds: offerTtlSeconds ?? this.offerTtlSeconds,
    );
  }
}

@immutable
class P2pIceDiagnostics {
  const P2pIceDiagnostics({
    this.hostCount = 0,
    this.srflxCount = 0,
    this.prflxCount = 0,
    this.relayCount = 0,
    this.ipv4Count = 0,
    this.ipv6Count = 0,
    this.gatheringDurationMs = 0,
    this.iceState = 'new',
    this.peerState = 'new',
    this.candidates = const <String>[],
  });

  final int hostCount;
  final int srflxCount;
  final int prflxCount;
  final int relayCount;
  final int ipv4Count;
  final int ipv6Count;
  final int gatheringDurationMs;
  final String iceState;
  final String peerState;
  final List<String> candidates;

  int get totalCandidates => hostCount + srflxCount + prflxCount + relayCount;

  P2pIceDiagnostics copyWith({
    int? hostCount,
    int? srflxCount,
    int? prflxCount,
    int? relayCount,
    int? ipv4Count,
    int? ipv6Count,
    int? gatheringDurationMs,
    String? iceState,
    String? peerState,
    List<String>? candidates,
  }) {
    return P2pIceDiagnostics(
      hostCount: hostCount ?? this.hostCount,
      srflxCount: srflxCount ?? this.srflxCount,
      prflxCount: prflxCount ?? this.prflxCount,
      relayCount: relayCount ?? this.relayCount,
      ipv4Count: ipv4Count ?? this.ipv4Count,
      ipv6Count: ipv6Count ?? this.ipv6Count,
      gatheringDurationMs: gatheringDurationMs ?? this.gatheringDurationMs,
      iceState: iceState ?? this.iceState,
      peerState: peerState ?? this.peerState,
      candidates: candidates ?? this.candidates,
    );
  }
}

@immutable
class P2pTransferSession {
  const P2pTransferSession({
    required this.transferId,
    required this.chatId,
    this.messageId,
    required this.peerLabel,
    required this.direction,
    required this.status,
    required this.file,
    required this.createdAt,
    required this.updatedAt,
    this.bytesTransferred = 0,
    this.speedBytesPerSec = 0,
    this.etaSeconds,
    this.offer,
    this.answer,
    this.localFilePath,
    this.openReadStream,
    this.savedFilePath,
    this.computedSha256,
    this.sha256Verified,
    this.errorMessage,
    this.diagnostics = const P2pIceDiagnostics(),
    this.isChatOpen = false,
  });

  final String transferId;
  final String chatId;
  final String? messageId;
  final String peerLabel;
  final P2pTransferDirection direction;
  final P2pTransferStatus status;
  final P2pFileMetadata file;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int bytesTransferred;
  final double speedBytesPerSec;
  final int? etaSeconds;
  final P2pSignalMessage? offer;
  final P2pSignalMessage? answer;
  final String? localFilePath;
  final Stream<Uint8List> Function()? openReadStream;
  final String? savedFilePath;
  final String? computedSha256;
  final bool? sha256Verified;
  final String? errorMessage;
  final P2pIceDiagnostics diagnostics;
  final bool isChatOpen;

  bool get canRetry =>
      openReadStream != null ||
      (localFilePath != null && localFilePath!.isNotEmpty);

  double get progress {
    if (file.size <= 0)
      return status == P2pTransferStatus.completed ? 1.0 : 0.0;
    return (bytesTransferred / file.size).clamp(0.0, 1.0);
  }

  bool get isOfferExpired {
    final exp = offer?.expiresAt;
    if (exp == null) return false;
    return DateTime.now().millisecondsSinceEpoch > exp;
  }

  P2pTransferSession copyWith({
    String? messageId,
    String? peerLabel,
    P2pTransferStatus? status,
    P2pFileMetadata? file,
    DateTime? updatedAt,
    int? bytesTransferred,
    double? speedBytesPerSec,
    int? etaSeconds,
    bool clearEta = false,
    P2pSignalMessage? offer,
    P2pSignalMessage? answer,
    String? localFilePath,
    Stream<Uint8List> Function()? openReadStream,
    String? savedFilePath,
    String? computedSha256,
    bool? sha256Verified,
    String? errorMessage,
    bool clearError = false,
    P2pIceDiagnostics? diagnostics,
    bool? isChatOpen,
  }) {
    return P2pTransferSession(
      transferId: transferId,
      chatId: chatId,
      messageId: messageId ?? this.messageId,
      peerLabel: peerLabel ?? this.peerLabel,
      direction: direction,
      status: status ?? this.status,
      file: file ?? this.file,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
      bytesTransferred: bytesTransferred ?? this.bytesTransferred,
      speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
      etaSeconds: clearEta ? null : (etaSeconds ?? this.etaSeconds),
      offer: offer ?? this.offer,
      answer: answer ?? this.answer,
      localFilePath: localFilePath ?? this.localFilePath,
      openReadStream: openReadStream ?? this.openReadStream,
      savedFilePath: savedFilePath ?? this.savedFilePath,
      computedSha256: computedSha256 ?? this.computedSha256,
      sha256Verified: sha256Verified ?? this.sha256Verified,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      diagnostics: diagnostics ?? this.diagnostics,
      isChatOpen: isChatOpen ?? this.isChatOpen,
    );
  }
}

String formatBytesCompact(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

String formatSpeedCompact(double bytesPerSec) {
  if (bytesPerSec <= 0) return '0 B/s';
  return '${formatBytesCompact(bytesPerSec.round())}/s';
}

String formatEtaCompact(int? seconds) {
  if (seconds == null || seconds < 0) return '';
  if (seconds < 60) return '${seconds}s left';
  final mins = seconds ~/ 60;
  final secs = seconds % 60;
  if (mins < 60) return '${mins}m ${secs}s left';
  final hours = mins ~/ 60;
  final remMins = mins % 60;
  return '${hours}h ${remMins}m left';
}
