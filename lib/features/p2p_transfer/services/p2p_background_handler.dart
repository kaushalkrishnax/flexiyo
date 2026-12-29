import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flexiyo/features/p2p_transfer/models/p2p_transfer_models.dart';
import 'package:flexiyo/features/p2p_transfer/providers/p2p_auto_accept_provider.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_foreground_service.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_local_store.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_state_api.dart';
import 'package:flexiyo/services/local_notifications_service.dart';
import 'package:flutter/foundation.dart';

@pragma('vm:entry-point')
Future<void> p2pFirebaseBackgroundHandler(RemoteMessage message) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await Firebase.initializeApp();
  } catch (_) {}

  final data = message.data;
  if (data['type'] != 'p2p_state' && data['type'] != 'p2p_invite') return;

  final status = data['status']?.toString();
  final transferId = data['transferId']?.toString() ?? '';
  final messageId = data['messageId']?.toString() ?? '';
  if (status == 'accepted') {
    final pending = await P2pLocalStore.instance.getPendingFile(transferId);
    final label = pending?.fileName ?? 'file';
    await P2pForegroundService.start(
      title: 'Sending $label',
      message: 'Connecting direct in background',
    );
    return;
  }

  if (data['type'] != 'p2p_invite') return;

  final fileName = data['fileName']?.toString() ?? 'a file';
  final fileSize = int.tryParse(data['fileSize']?.toString() ?? '') ?? 0;
  final senderName = data['senderName']?.toString() ?? 'Someone';
  final isFriend = data['isFriend'] == 'true';
  final chatId = data['chatId']?.toString() ?? 'p2p';

  final settings = await P2pAutoAcceptSettings.load();
  final eligible = await _canAutoAccept(
    settings: settings,
    isFriend: isFriend,
    fileSize: fileSize,
  );

  if (!eligible) {
    await LocalNotificationsService.instance.showP2pInvite(
      title: senderName,
      body: '$senderName wants to send $fileName (${formatBytesCompact(fileSize)})',
      tag: chatId,
    );
    return;
  }

  if (messageId.isNotEmpty && transferId.isNotEmpty) {
    await P2pStateApi().updateMilestone(
      messageId: messageId,
      transferId: transferId,
      status: 'accepted',
    );
  }
  await P2pForegroundService.start(
    title: 'Receiving $fileName',
    message: 'Auto-accepted from $senderName',
  );
}

Future<bool> _canAutoAccept({
  required P2pAutoAcceptSettings settings,
  required bool isFriend,
  required int fileSize,
}) async {
  if (settings.mode != P2pAutoAcceptMode.friendsOnly) return false;
  if (!isFriend) return false;

  final maxBytes = settings.maxFileSizeBytes;
  if (maxBytes != null && fileSize > maxBytes) return false;

  if (settings.wifiOnly) {
    try {
      final results = await Connectivity().checkConnectivity();
      if (!results.contains(ConnectivityResult.wifi)) return false;
    } catch (_) {
      return false;
    }
  }

  return true;
}
