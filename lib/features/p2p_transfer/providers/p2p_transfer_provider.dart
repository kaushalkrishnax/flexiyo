import 'dart:async';
import 'dart:collection';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flexiyo/features/p2p_transfer/models/p2p_signal_message.dart';
import 'package:flexiyo/features/p2p_transfer/models/p2p_transfer_models.dart';
import 'package:flexiyo/features/p2p_transfer/providers/p2p_auto_accept_provider.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_foreground_service.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_local_store.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_state_api.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_webrtc_engine.dart';
import 'package:flexiyo/providers/chat/chat_room_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

typedef P2pSignalSender = void Function(Map<String, dynamic> frame);

@immutable
class P2pTransferState {
  const P2pTransferState({
    this.sessions = const <String, P2pTransferSession>{},
    this.openChatIds = const <String>{},
  });

  final Map<String, P2pTransferSession> sessions;
  final Set<String> openChatIds;

  P2pTransferState copyWith({
    Map<String, P2pTransferSession>? sessions,
    Set<String>? openChatIds,
  }) {
    return P2pTransferState(
      sessions: sessions ?? this.sessions,
      openChatIds: openChatIds ?? this.openChatIds,
    );
  }
}

class P2pTransferController extends Notifier<P2pTransferState> {
  final Map<String, P2pWebRtcEngine> _engines = <String, P2pWebRtcEngine>{};
  final Map<String, P2pSignalSender> _wsSenders = <String, P2pSignalSender>{};
  final Map<String, int> _lastNotificationPercent = <String, int>{};
  final Queue<String> _pendingQueue = Queue<String>();
  final P2pStateApi _stateApi = P2pStateApi();
  final _uuid = const Uuid();
  String? _activeTransferId;

  @override
  P2pTransferState build() {
    ref.onDispose(() {
      for (final engine in _engines.values) {
        unawaited(engine.dispose());
      }
      _engines.clear();
      _wsSenders.clear();
      _pendingQueue.clear();
    });
    return const P2pTransferState();
  }

  void registerWsSender(String chatId, P2pSignalSender sender) {
    _wsSenders[chatId] = sender;
  }

  void unregisterWsSender(String chatId) {
    _wsSenders.remove(chatId);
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
    required String messageId,
    required String peerLabel,
    required P2pSignalMessage signal,
    required bool isMine,
  }) {
    final existing = state.sessions[signal.transferId];

    if ((signal.type == P2pSignalType.invite ||
            signal.type == P2pSignalType.offer) &&
        signal.file != null) {
      if (existing != null) {
        final incomingTerminal = _statusFromString(signal.status);
        if (incomingTerminal != null && !existing.status.isTerminal) {
          _upsertSession(
            existing.copyWith(
              messageId: existing.messageId ?? messageId,
              status: incomingTerminal,
              bytesTransferred: incomingTerminal == P2pTransferStatus.completed
                  ? existing.file.size
                  : existing.bytesTransferred,
              computedSha256: signal.sha256 ?? existing.computedSha256,
              errorMessage: signal.reason ?? existing.errorMessage,
            ),
            persist: false,
          );
          return;
        }
        if (existing.messageId == null) {
          _upsertSession(existing.copyWith(messageId: messageId));
        }
        return;
      }
      final now = DateTime.fromMillisecondsSinceEpoch(signal.createdAt);
      final initialStatus = _statusFromString(signal.status) ??
          P2pTransferStatus.awaitingAccept;
      final session = P2pTransferSession(
        transferId: signal.transferId,
        chatId: chatId,
        messageId: messageId,
        peerLabel: peerLabel,
        direction:
            isMine ? P2pTransferDirection.send : P2pTransferDirection.receive,
        status: initialStatus,
        bytesTransferred:
            initialStatus == P2pTransferStatus.completed ? signal.file!.size : 0,
        file: signal.file!,
        createdAt: now,
        updatedAt: now,
        offer: signal,
      );
      _upsertSession(session, persist: false);
      if (!isMine && initialStatus == P2pTransferStatus.awaitingAccept) {
        unawaited(_maybeAutoAccept(session));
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
          errorMessage: signal.reason ?? kDirectP2pFailureMessage,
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

  // Handles server broadcast milestone events from POST /api/p2p/transfers/:messageId/state.
  void handleServerStateEvent(Map<String, dynamic> event) {
    final transferId = event['transferId'] as String?;
    final status = event['status'] as String?;
    final messageId = event['messageId'] as String?;
    if (transferId == null || status == null) return;
    final session = state.sessions[transferId];
    if (session == null) return;

    if (status == 'accepted' &&
        session.direction == P2pTransferDirection.send &&
        !session.status.isTerminal &&
        !_engines.containsKey(transferId)) {
      _upsertSession(session.copyWith(
        messageId: messageId ?? session.messageId,
        status: P2pTransferStatus.connecting,
      ));
      unawaited(_enqueueOrStartSenderIce(transferId));
      return;
    }

    if (status == 'declined' && !session.status.isTerminal) {
      _upsertSession(session.copyWith(status: P2pTransferStatus.declined));
      unawaited(_cleanupEngine(transferId));
    } else if (status == 'cancelled' && !session.status.isTerminal) {
      _upsertSession(session.copyWith(status: P2pTransferStatus.cancelled));
      unawaited(_cleanupEngine(transferId));
    } else if (status == 'expired' && !session.status.isTerminal) {
      _upsertSession(session.copyWith(status: P2pTransferStatus.expired));
      unawaited(_cleanupEngine(transferId));
    } else if (status == 'failed' && !session.status.isTerminal) {
      final meta = event['meta'];
      final reason = meta is Map ? meta['reason']?.toString() : null;
      _upsertSession(session.copyWith(
        status: P2pTransferStatus.failed,
        errorMessage: reason == 'sender_file_missing'
            ? 'Sender no longer has this file.'
            : kDirectP2pFailureMessage,
      ));
      unawaited(_cleanupEngine(transferId));
    } else if (status == 'completed' && !session.status.isTerminal) {
      _upsertSession(session.copyWith(
        status: P2pTransferStatus.completed,
        bytesTransferred: session.file.size,
        sha256Verified: true,
      ));
      unawaited(_cleanupEngine(transferId));
    }
  }

  // Handles ephemeral SDP offer/answer frames relayed over the ChatRoom WebSocket.
  void handleEphemeralSignal(Map<String, dynamic> event) {
    final transferId = event['transferId'] as String?;
    final signalType = event['signalType'] as String?;
    if (transferId == null || signalType == null) return;

    final session = state.sessions[transferId];
    if (session == null) return;

    if (signalType == 'accept' &&
        session.direction == P2pTransferDirection.send &&
        !session.status.isTerminal &&
        !_engines.containsKey(transferId)) {
      _upsertSession(session.copyWith(status: P2pTransferStatus.connecting));
      unawaited(_enqueueOrStartSenderIce(transferId));
      return;
    }

    final sdp = event['sdp'] as String?;
    final sdpType = event['sdpType'] as String?;
    final iceComplete = event['iceComplete'] == true;
    if (sdp == null || sdp.isEmpty || sdpType == null) return;

    final rtc = P2pRtcPayload(
      sdp: sdp,
      sdpType: sdpType,
      iceComplete: iceComplete,
    );

    if (signalType == 'offer' &&
        session.direction == P2pTransferDirection.receive) {
      unawaited(_handleReceiverGotOffer(transferId, rtc));
    } else if (signalType == 'answer' &&
        session.direction == P2pTransferDirection.send) {
      final engine = _engines[transferId];
      if (engine != null) {
        unawaited(engine.applyAnswer(rtc));
      }
    }
  }

  // Step 1: send lightweight invite message with no ICE candidates yet.
  Future<void> sendInvite({
    required String chatId,
    required String peerLabel,
    required Stream<Uint8List> Function() openReadStream,
    String? filePath,
    required String fileName,
    required int fileSize,
    required String mime,
  }) async {
    final transferId = _uuid.v4();
    final messageId = _uuid.v4();
    final fileMeta = P2pFileMetadata(
      name: fileName,
      size: fileSize,
      mime: mime.isEmpty ? 'application/octet-stream' : mime,
    );
    final invite = P2pSignalMessage.createInvite(
      transferId: transferId,
      file: fileMeta,
    );
    final now = DateTime.now();

    _upsertSession(P2pTransferSession(
      transferId: transferId,
      chatId: chatId,
      messageId: messageId,
      peerLabel: peerLabel,
      direction: P2pTransferDirection.send,
      status: P2pTransferStatus.awaitingAccept,
      file: fileMeta,
      createdAt: now,
      updatedAt: now,
      offer: invite,
      localFilePath: filePath,
      openReadStream: openReadStream,
    ));

    if (filePath != null && filePath.isNotEmpty) {
      await P2pLocalStore.instance.savePendingFile(P2pPendingFileRecord(
        transferId: transferId,
        messageId: messageId,
        chatId: chatId,
        filePath: filePath,
        fileName: fileName,
        fileSize: fileSize,
        mime: fileMeta.mime,
      ));
    }

    await _sendChatEnvelope(
      chatId,
      invite.toEnvelopeString(),
      messageId: messageId,
    );
  }

  // Step 2 (receiver): mark accepted on backend and wait for fresh ephemeral offer.
  Future<void> _maybeAutoAccept(P2pTransferSession session) async {
    final settings = await P2pAutoAcceptSettings.load();
    if (settings.mode != P2pAutoAcceptMode.friendsOnly) return;

    final maxBytes = settings.maxFileSizeBytes;
    if (maxBytes != null && session.file.size > maxBytes) return;

    if (settings.wifiOnly && !kIsWeb) {
      try {
        final results = await Connectivity().checkConnectivity();
        if (!results.contains(ConnectivityResult.wifi)) return;
      } catch (_) {
        return;
      }
    }

    final maxCount = settings.maxFilesPerWindow;
    if (maxCount != null) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final windowMs =
          settings.rateWindow == P2pRateWindow.hour ? 3600000 : 86400000;
      final timestamps = await P2pLocalStore.instance.getAutoAcceptTimestamps();
      final recent = timestamps.where((ts) => nowMs - ts <= windowMs).length;
      if (recent >= maxCount) return;
    }

    final current = state.sessions[session.transferId];
    if (current == null || current.status != P2pTransferStatus.awaitingAccept) {
      return;
    }
    await P2pLocalStore.instance.recordAutoAcceptTimestamp(
      DateTime.now().millisecondsSinceEpoch,
    );
    await acceptInvite(session.transferId);
  }

  Future<void> acceptInvite(String transferId) async {
    final session = state.sessions[transferId];
    final invite = session?.offer;
    if (session == null || invite == null) return;

    _upsertSession(session.copyWith(
      status: P2pTransferStatus.connecting,
      clearError: true,
    ));

    await P2pForegroundService.start(
      title: 'Connecting direct',
      message: 'Preparing to receive ${session.file.name}',
    );

    final wsSender = _wsSenders[session.chatId];
    if (wsSender != null) {
      wsSender(<String, dynamic>{
        'type': 'p2p_signal',
        'transferId': transferId,
        'messageId': session.messageId ?? '',
        'signalType': 'accept',
      });
    }

    var stateSynced = false;
    if (session.messageId != null) {
      stateSynced = await _stateApi.updateMilestone(
        messageId: session.messageId!,
        transferId: transferId,
        status: 'accepted',
      );
    }

    if (!stateSynced && wsSender == null && invite.rtc == null) {
      await _cleanupEngine(transferId);
      _upsertSession(session.copyWith(
        status: P2pTransferStatus.failed,
        errorMessage: kDirectP2pFailureMessage,
      ));
      return;
    }

    // Legacy offers that already carried an SDP can answer immediately.
    if (invite.rtc != null) {
      await _handleReceiverGotOffer(transferId, invite.rtc!);
    }
  }

  Future<void> _enqueueOrStartSenderIce(String transferId) async {
    if (_activeTransferId != null && _activeTransferId != transferId) {
      if (!_pendingQueue.contains(transferId)) {
        _pendingQueue.add(transferId);
      }
      return;
    }
    _activeTransferId = transferId;
    final session = state.sessions[transferId];
    if (session == null) return;

    final openStream = session.openReadStream;
    if (openStream == null) {
      _upsertSession(session.copyWith(
        status: P2pTransferStatus.failed,
        errorMessage: 'Sender no longer has this file.',
      ));
      if (session.messageId != null) {
        unawaited(_stateApi.updateMilestone(
          messageId: session.messageId!,
          transferId: transferId,
          status: 'failed',
          reason: 'sender_file_missing',
        ));
      }
      _activeTransferId = null;
      return;
    }

    final engine = _createEngine(transferId);
    _engines[transferId] = engine;

    try {
      await P2pForegroundService.start(
        title: 'Connecting direct',
        message: 'Sending ${session.file.name}',
      );
      final offerRtc = await engine.createOffer(
        openReadStream: openStream,
        filePath: session.localFilePath,
        fileMeta: session.file,
      );
      _wsSenders[session.chatId]?.call(<String, dynamic>{
        'type': 'p2p_signal',
        'transferId': transferId,
        'messageId': session.messageId ?? '',
        'signalType': 'offer',
        'sdp': offerRtc.sdp,
        'sdpType': offerRtc.sdpType,
        'iceComplete': offerRtc.iceComplete,
      });
    } catch (_) {
      await _cleanupEngine(transferId);
      final current = state.sessions[transferId];
      if (current != null) {
        _upsertSession(current.copyWith(
          status: P2pTransferStatus.failed,
          errorMessage: kDirectP2pFailureMessage,
        ));
      }
    }
  }

  Future<void> _handleReceiverGotOffer(
    String transferId,
    P2pRtcPayload offerRtc,
  ) async {
    final session = state.sessions[transferId];
    if (session == null || _engines.containsKey(transferId)) return;

    _activeTransferId = transferId;
    final engine = _createEngine(transferId);
    _engines[transferId] = engine;

    try {
      final answerRtc = await engine.acceptOffer(
        fileMeta: session.file,
        offerRtc: offerRtc,
      );
      _wsSenders[session.chatId]?.call(<String, dynamic>{
        'type': 'p2p_signal',
        'transferId': transferId,
        'messageId': session.messageId ?? '',
        'signalType': 'answer',
        'sdp': answerRtc.sdp,
        'sdpType': answerRtc.sdpType,
        'iceComplete': answerRtc.iceComplete,
      });
    } catch (_) {
      await _cleanupEngine(transferId);
      final current = state.sessions[transferId];
      if (current != null) {
        _upsertSession(current.copyWith(
          status: P2pTransferStatus.failed,
          errorMessage: kDirectP2pFailureMessage,
        ));
      }
    }
  }

  Future<void> declineInvite(String transferId) async {
    final session = state.sessions[transferId];
    if (session == null) return;
    _upsertSession(session.copyWith(status: P2pTransferStatus.declined));
    if (session.messageId != null) {
      await _stateApi.updateMilestone(
        messageId: session.messageId!,
        transferId: transferId,
        status: 'declined',
      );
    }
  }

  Future<void> cancelTransfer(String transferId) async {
    final session = state.sessions[transferId];
    if (session == null) return;
    _pendingQueue.remove(transferId);
    final engine = _engines.remove(transferId);
    if (engine != null) {
      await engine.cancel();
    }
    _upsertSession(session.copyWith(status: P2pTransferStatus.cancelled));
    if (session.messageId != null) {
      unawaited(_stateApi.updateMilestone(
        messageId: session.messageId!,
        transferId: transferId,
        status: 'cancelled',
      ));
    }
    await _finishActiveSlot(transferId);
  }

  P2pWebRtcEngine _createEngine(String transferId) {
    return P2pWebRtcEngine(
      transferId: transferId,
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
            ? ((bytesTransferred / current.file.size) * 100).round().clamp(0, 100)
            : 0;
        final prevPct = _lastNotificationPercent[transferId] ?? -1;
        if (pct != prevPct && (pct % 2 == 0 || pct == 100)) {
          _lastNotificationPercent[transferId] = pct;
          final verb = current.direction == P2pTransferDirection.send
              ? 'Sending'
              : 'Receiving';
          final mbps = (speedBytesPerSec / (1024 * 1024)).toStringAsFixed(1);
          unawaited(P2pForegroundService.updateProgress(
            title: '$verb ${current.file.name}',
            message: '$pct%  $mbps MB/s',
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
          if (savedPath != null && savedPath.isNotEmpty) {
            unawaited(P2pLocalStore.instance
                .saveReceivedFilePath(transferId, savedPath));
          }
          if (current.messageId != null) {
            unawaited(_stateApi.updateMilestone(
              messageId: current.messageId!,
              transferId: transferId,
              status: 'completed',
              bytesTransferred: current.file.size,
              sha256: sha256,
            ));
          }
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
          if (current.messageId != null) {
            unawaited(_stateApi.updateMilestone(
              messageId: current.messageId!,
              transferId: transferId,
              status: 'failed',
              reason: 'direct_connection_failed',
            ));
          }
        }
        unawaited(_cleanupEngine(transferId));
      },
    );
  }

  Future<void> _cleanupEngine(String transferId) async {
    final engine = _engines.remove(transferId);
    _lastNotificationPercent.remove(transferId);
    if (engine != null) {
      await engine.dispose();
    }
    await _finishActiveSlot(transferId);
  }

  Future<void> _finishActiveSlot(String transferId) async {
    if (_activeTransferId == transferId) {
      _activeTransferId = null;
    }
    if (_engines.isEmpty) {
      await P2pForegroundService.stop();
    }
    if (_activeTransferId == null && _pendingQueue.isNotEmpty) {
      final next = _pendingQueue.removeFirst();
      unawaited(_enqueueOrStartSenderIce(next));
    }
  }

  // Keeps autoDispose chatProvider alive only while the invite message sends.
  Future<void> _sendChatEnvelope(
    String chatId,
    String envelope, {
    String? messageId,
  }) async {
    final sub = ref.listen(chatProvider(chatId), (_, __) {});
    try {
      await ref
          .read(chatProvider(chatId).notifier)
          .sendMessage(envelope, messageId: messageId);
    } finally {
      sub.close();
    }
  }

  P2pTransferStatus? _statusFromString(String? raw) {
    return switch (raw) {
      'completed' => P2pTransferStatus.completed,
      'cancelled' => P2pTransferStatus.cancelled,
      'declined' => P2pTransferStatus.declined,
      'failed' => P2pTransferStatus.failed,
      'expired' => P2pTransferStatus.expired,
      _ => null,
    };
  }

  final Set<String> _editedTerminalKeys = <String>{};

  void _upsertSession(P2pTransferSession session, {bool persist = true}) {
    final next = Map<String, P2pTransferSession>.from(state.sessions);
    next[session.transferId] = session;
    state = state.copyWith(sessions: next);

    if (persist &&
        session.direction == P2pTransferDirection.send &&
        session.status.isTerminal) {
      final key = '${session.transferId}:${session.status.name}';
      if (_editedTerminalKeys.add(key)) {
        unawaited(_editOfferEnvelopeStatus(session));
      }
    }
  }

  Future<void> _editOfferEnvelopeStatus(P2pTransferSession session) async {
    final messageId = session.messageId;
    final offer = session.offer;
    if (messageId == null || offer == null) return;
    final updatedSignal = P2pSignalMessage(
      type: offer.type,
      transferId: offer.transferId,
      createdAt: offer.createdAt,
      file: offer.file,
      status: session.status.name,
      sha256: session.computedSha256 ?? offer.sha256,
      reason: session.errorMessage ?? offer.reason,
    );
    final sub = ref.listen(chatProvider(session.chatId), (_, __) {});
    try {
      await ref
          .read(chatProvider(session.chatId).notifier)
          .editMessage(messageId, updatedSignal.toEnvelopeString());
    } catch (_) {
      _editedTerminalKeys.remove('${session.transferId}:${session.status.name}');
    } finally {
      sub.close();
    }
  }
}

final p2pTransferProvider =
    NotifierProvider<P2pTransferController, P2pTransferState>(
  P2pTransferController.new,
);
