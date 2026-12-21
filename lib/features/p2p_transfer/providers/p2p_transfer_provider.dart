import 'dart:async';

import 'package:flexiyo/features/p2p_transfer/models/p2p_signal_message.dart';
import 'package:flexiyo/features/p2p_transfer/models/p2p_transfer_models.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_foreground_service.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_webrtc_engine.dart';
import 'package:flexiyo/providers/chat/chat_room_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

@immutable
class P2pTransferState {
  const P2pTransferState({
    this.sessions = const <String, P2pTransferSession>{},
    this.tuning = const P2pNetworkTuning(),
    this.selectedTransferId,
    this.openChatIds = const <String>{},
  });

  final Map<String, P2pTransferSession> sessions;
  final P2pNetworkTuning tuning;
  final String? selectedTransferId;
  final Set<String> openChatIds;

  List<P2pTransferSession> get orderedSessions {
    final list = sessions.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  List<P2pTransferSession> get activeSessions => orderedSessions
      .where((s) =>
          s.status.isActive || s.status == P2pTransferStatus.awaitingAccept)
      .toList();

  List<P2pTransferSession> get historySessions =>
      orderedSessions.where((s) => s.status.isTerminal).toList();

  P2pTransferState copyWith({
    Map<String, P2pTransferSession>? sessions,
    P2pNetworkTuning? tuning,
    String? selectedTransferId,
    bool clearSelected = false,
    Set<String>? openChatIds,
  }) {
    return P2pTransferState(
      sessions: sessions ?? this.sessions,
      tuning: tuning ?? this.tuning,
      selectedTransferId: clearSelected
          ? null
          : (selectedTransferId ?? this.selectedTransferId),
      openChatIds: openChatIds ?? this.openChatIds,
    );
  }
}

class P2pTransferController extends Notifier<P2pTransferState> {
  final Map<String, P2pWebRtcEngine> _engines = <String, P2pWebRtcEngine>{};
  final Set<String> _appliedAnswerIds = <String>{};
  final Map<String, int> _lastNotificationPercent = <String, int>{};
  final _uuid = const Uuid();

  @override
  P2pTransferState build() {
    ref.onDispose(() {
      for (final engine in _engines.values) {
        unawaited(engine.dispose());
      }
      _engines.clear();
    });
    return const P2pTransferState();
  }

  void updateTuning(P2pNetworkTuning tuning) {
    state = state.copyWith(tuning: tuning);
  }

  void selectTransfer(String? transferId) {
    state = transferId == null
        ? state.copyWith(clearSelected: true)
        : state.copyWith(selectedTransferId: transferId);
  }

  void markChatOpen(String chatId, bool isOpen) {
    final updated = Set<String>.from(state.openChatIds);
    if (isOpen) {
      updated.add(chatId);
    } else {
      updated.remove(chatId);
    }
    state = state.copyWith(openChatIds: updated);
  }

  void syncFromSignal({
    required String chatId,
    required String peerLabel,
    required P2pSignalMessage signal,
    required bool isMine,
  }) {
    final existing = state.sessions[signal.transferId];

    if (signal.type == P2pSignalType.offer && signal.file != null) {
      if (existing != null) {
        if (existing.status == P2pTransferStatus.awaitingAccept &&
            signal.isExpired) {
          _upsertSession(existing.copyWith(status: P2pTransferStatus.expired));
        }
        return;
      }
      final now = DateTime.fromMillisecondsSinceEpoch(signal.createdAt);
      final initialStatus = signal.isExpired
          ? P2pTransferStatus.expired
          : P2pTransferStatus.awaitingAccept;
      _upsertSession(P2pTransferSession(
        transferId: signal.transferId,
        chatId: chatId,
        peerLabel: peerLabel,
        direction:
            isMine ? P2pTransferDirection.send : P2pTransferDirection.receive,
        status: initialStatus,
        file: signal.file!,
        createdAt: now,
        updatedAt: now,
        offer: signal,
      ));
      return;
    }

    if (signal.type == P2pSignalType.answer && signal.rtc != null) {
      if (existing == null) return;
      final updated = existing.copyWith(answer: signal);
      _upsertSession(updated);
      if (!isMine &&
          existing.direction == P2pTransferDirection.send &&
          _engines.containsKey(signal.transferId) &&
          !_appliedAnswerIds.contains(signal.transferId)) {
        _appliedAnswerIds.add(signal.transferId);
        unawaited(_applyIncomingAnswer(signal.transferId, signal.rtc!));
      }
      return;
    }

    if (signal.type == P2pSignalType.status && existing != null) {
      final status = signal.status;
      if (status == 'declined' && !existing.status.isTerminal) {
        _upsertSession(existing.copyWith(status: P2pTransferStatus.declined));
        unawaited(_cleanupEngine(signal.transferId));
      } else if (status == 'cancelled' && !existing.status.isTerminal) {
        _upsertSession(existing.copyWith(status: P2pTransferStatus.cancelled));
        unawaited(_cleanupEngine(signal.transferId));
      } else if (status == 'failed' && !existing.status.isTerminal) {
        _upsertSession(existing.copyWith(
          status: P2pTransferStatus.failed,
          errorMessage: signal.reason ?? 'Peer reported transfer failure.',
        ));
        unawaited(_cleanupEngine(signal.transferId));
      } else if (status == 'completed' && !existing.status.isTerminal) {
        _upsertSession(existing.copyWith(
          status: P2pTransferStatus.completed,
          bytesTransferred: existing.file.size,
          computedSha256: signal.sha256 ?? existing.computedSha256,
          sha256Verified: true,
        ));
        unawaited(_cleanupEngine(signal.transferId));
      }
    }
  }

  Future<void> startSend({
    required String chatId,
    required String peerLabel,
    required Stream<Uint8List> Function() openReadStream,
    String? filePath,
    required String fileName,
    required int fileSize,
    required String mime,
  }) async {
    final transferId = _uuid.v4();
    final chunkSize = state.tuning.chunkSize;
    final totalChunks =
        fileSize == 0 ? 0 : (fileSize + chunkSize - 1) ~/ chunkSize;
    final fileMeta = P2pFileMetadata(
      name: fileName,
      size: fileSize,
      mime: mime.isEmpty ? 'application/octet-stream' : mime,
      chunkSize: chunkSize,
      totalChunks: totalChunks,
    );
    final now = DateTime.now();

    _upsertSession(P2pTransferSession(
      transferId: transferId,
      chatId: chatId,
      peerLabel: peerLabel,
      direction: P2pTransferDirection.send,
      status: P2pTransferStatus.gatheringIce,
      file: fileMeta,
      createdAt: now,
      updatedAt: now,
      localFilePath: filePath,
      openReadStream: openReadStream,
    ));

    final engine = _createEngine(transferId);
    _engines[transferId] = engine;

    try {
      await P2pForegroundService.start(
        title: 'Sending $fileName',
        message: 'Preparing direct connection',
      );
      final rtcPayload = await engine.createOffer(
        openReadStream: openReadStream,
        filePath: filePath,
        fileMeta: fileMeta,
      );
      final offer = P2pSignalMessage.createOffer(
        transferId: transferId,
        file: fileMeta,
        rtc: rtcPayload,
        config: P2pIceConfig(ordered: state.tuning.ordered),
        ttlMs: state.tuning.offerTtlSeconds * 1000,
      );
      final current = state.sessions[transferId];
      if (current != null) {
        _upsertSession(current.copyWith(
          offer: offer,
          status: P2pTransferStatus.awaitingAccept,
        ));
      }
      await _sendChatEnvelope(chatId, offer.toEnvelopeString());
    } catch (e) {
      await _cleanupEngine(transferId);
      final current = state.sessions[transferId];
      if (current != null) {
        _upsertSession(current.copyWith(
          status: P2pTransferStatus.failed,
          errorMessage: 'Could not create direct offer: $e',
        ));
      }
    }
  }

  Future<void> acceptOffer(String transferId) async {
    final session = state.sessions[transferId];
    final offer = session?.offer;
    if (session == null || offer == null) return;

    if (offer.isExpired) {
      _upsertSession(session.copyWith(
        status: P2pTransferStatus.expired,
        errorMessage: 'This offer has expired. Ask the sender to retry.',
      ));
      return;
    }

    final engine = _createEngine(transferId);
    _engines[transferId] = engine;

    try {
      await P2pForegroundService.start(
        title: 'Receiving ${session.file.name}',
        message: 'Gathering direct connection candidates',
      );
      final answerRtc = await engine.acceptOffer(offer: offer);
      final answer = P2pSignalMessage.createAnswer(
        transferId: transferId,
        rtc: answerRtc,
      );
      final current = state.sessions[transferId];
      if (current != null) {
        _upsertSession(current.copyWith(
          answer: answer,
          status: P2pTransferStatus.connecting,
          clearError: true,
        ));
      }
      await _sendChatEnvelope(session.chatId, answer.toEnvelopeString());
    } catch (e) {
      await _cleanupEngine(transferId);
      final current = state.sessions[transferId];
      if (current != null) {
        _upsertSession(current.copyWith(
          status: P2pTransferStatus.failed,
          errorMessage: 'Could not accept offer: $e',
        ));
      }
    }
  }

  Future<void> _applyIncomingAnswer(
    String transferId,
    P2pRtcPayload answer,
  ) async {
    final engine = _engines[transferId];
    if (engine == null) return;
    try {
      await engine.applyAnswer(answer);
    } catch (e) {
      await _cleanupEngine(transferId);
      final current = state.sessions[transferId];
      if (current != null) {
        _upsertSession(current.copyWith(
          status: P2pTransferStatus.failed,
          errorMessage: 'Failed to apply peer answer: $e',
        ));
      }
    }
  }

  Future<void> declineOffer(String transferId) async {
    final session = state.sessions[transferId];
    if (session == null) return;
    _upsertSession(session.copyWith(status: P2pTransferStatus.declined));
    final statusMsg = P2pSignalMessage.createStatus(
      transferId: transferId,
      status: 'declined',
    );
    await _sendChatEnvelope(session.chatId, statusMsg.toEnvelopeString());
  }

  Future<void> cancelTransfer(String transferId) async {
    final session = state.sessions[transferId];
    if (session == null) return;
    final engine = _engines.remove(transferId);
    if (engine != null) {
      await engine.cancel();
    }
    _upsertSession(session.copyWith(status: P2pTransferStatus.cancelled));
    await _maybeStopForegroundService();
    final statusMsg = P2pSignalMessage.createStatus(
      transferId: transferId,
      status: 'cancelled',
    );
    await _sendChatEnvelope(session.chatId, statusMsg.toEnvelopeString());
  }

  Future<void> retryOffer(String transferId) async {
    final session = state.sessions[transferId];
    if (session == null) return;
    final openStream = session.openReadStream;
    if (session.direction != P2pTransferDirection.send || openStream == null) {
      return;
    }
    await startSend(
      chatId: session.chatId,
      peerLabel: session.peerLabel,
      openReadStream: openStream,
      filePath: session.localFilePath,
      fileName: session.file.name,
      fileSize: session.file.size,
      mime: session.file.mime,
    );
  }

  P2pWebRtcEngine _createEngine(String transferId) {
    return P2pWebRtcEngine(
      transferId: transferId,
      tuning: state.tuning,
      onStateChanged: (status) {
        final current = state.sessions[transferId];
        if (current == null) return;
        _upsertSession(current.copyWith(status: status));
      },
      onDiagnostics: (diagnostics) {
        final current = state.sessions[transferId];
        if (current == null) return;
        _upsertSession(current.copyWith(diagnostics: diagnostics));
      },
      onProgress: ({
        required int bytesTransferred,
        required double speedBytesPerSec,
        int? etaSeconds,
      }) {
        final current = state.sessions[transferId];
        if (current == null) return;
        _upsertSession(current.copyWith(
          bytesTransferred: bytesTransferred,
          speedBytesPerSec: speedBytesPerSec,
          etaSeconds: etaSeconds,
        ));
        final pct = current.file.size > 0
            ? ((bytesTransferred / current.file.size) * 100)
                .round()
                .clamp(0, 100)
            : 0;
        final prevPct = _lastNotificationPercent[transferId] ?? -1;
        if (pct != prevPct && (pct % 2 == 0 || pct == 100)) {
          _lastNotificationPercent[transferId] = pct;
          final verb = current.direction == P2pTransferDirection.send
              ? 'Sending'
              : 'Receiving';
          unawaited(P2pForegroundService.updateProgress(
            title: '$verb ${current.file.name}',
            message: '$pct%  ${formatSpeedCompact(speedBytesPerSec)}',
            progressPercent: pct,
          ));
        }
      },
      onCompleted: ({
        String? savedPath,
        required String sha256,
        required bool verified,
      }) {
        final current = state.sessions[transferId];
        if (current != null) {
          _upsertSession(current.copyWith(
            status: P2pTransferStatus.completed,
            bytesTransferred: current.file.size,
            savedFilePath: savedPath ?? current.savedFilePath,
            computedSha256: sha256,
            sha256Verified: verified,
            clearEta: true,
          ));
          unawaited(_notifyChatStatusIfClosed(
            current.chatId,
            transferId,
            status: 'completed',
            sha256: sha256,
          ));
        }
        unawaited(_cleanupEngine(transferId));
      },
      onError: (message) {
        final current = state.sessions[transferId];
        if (current != null) {
          _upsertSession(current.copyWith(
            status: P2pTransferStatus.failed,
            errorMessage: message,
            clearEta: true,
          ));
          unawaited(_notifyChatStatusIfClosed(
            current.chatId,
            transferId,
            status: 'failed',
            reason: message,
          ));
        }
        unawaited(_cleanupEngine(transferId));
      },
    );
  }

  Future<void> _notifyChatStatusIfClosed(
    String chatId,
    String transferId, {
    required String status,
    String? reason,
    String? sha256,
  }) async {
    if (state.openChatIds.contains(chatId)) return;
    try {
      final signal = P2pSignalMessage.createStatus(
        transferId: transferId,
        status: status,
        reason: reason,
        sha256: sha256,
      );
      await _sendChatEnvelope(chatId, signal.toEnvelopeString());
    } catch (_) {}
  }

  // Keeps autoDispose chatProvider alive only until the signaling message finishes sending.
  Future<void> _sendChatEnvelope(String chatId, String envelope) async {
    final sub = ref.listen(chatProvider(chatId), (_, __) {});
    try {
      await ref.read(chatProvider(chatId).notifier).sendMessage(envelope);
    } finally {
      sub.close();
    }
  }

  Future<void> _cleanupEngine(String transferId) async {
    final engine = _engines.remove(transferId);
    _lastNotificationPercent.remove(transferId);
    if (engine != null) {
      await engine.dispose();
    }
    await _maybeStopForegroundService();
  }

  Future<void> _maybeStopForegroundService() async {
    if (_engines.isEmpty) {
      await P2pForegroundService.stop();
    }
  }

  void _upsertSession(P2pTransferSession session) {
    final next = Map<String, P2pTransferSession>.from(state.sessions);
    next[session.transferId] = session;
    state = state.copyWith(sessions: next);
  }
}

final p2pTransferProvider =
    NotifierProvider<P2pTransferController, P2pTransferState>(
  P2pTransferController.new,
);
