import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flexiyo/services/calls/call_background_handler.dart';
import 'package:flexiyo/models/calls/call_signal_message.dart';
import 'package:flexiyo/services/p2p_transfer/p2p_background_handler.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/chat_crypto_service.dart';
import 'package:flexiyo/services/local_notifications_service.dart';
import 'package:flexiyo/storage/local_chat_key_store.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

const String _receiveNotifKey = 'flexiyo.notif.receive';
const String _showContentNotifKey = 'flexiyo.notif.show_content';

String formatNotificationPreview(String plaintext) {
  final trimmed = plaintext.trim();
  if (trimmed.isEmpty) return 'New message';
  if (trimmed.startsWith('FYMEDIA_GROUP:')) return 'Sent photos';
  if (trimmed.startsWith('FYGROUPINVITE:')) return 'Sent a group invite';
  if (trimmed.startsWith('FYCHATUPD:')) return 'Chat updated';
  if (trimmed.startsWith('FY_P2P_FILE:')) return 'Sent a file';
  if (trimmed.startsWith(kCallMessagePrefix)) {
    final call = CallSignalMessage.tryParse(trimmed);
    return call?.previewLabel ?? 'Audio call';
  }
  if (trimmed.startsWith('FY_PVT_FEED_REPLY:')) {
    try {
      final parsed = jsonDecode(trimmed.substring('FY_PVT_FEED_REPLY:'.length));
      if (parsed is Map<String, dynamic>) {
        final replyText = parsed['replyText']?.toString().trim() ?? '';
        if (replyText.isNotEmpty) return replyText;
        return parsed['type'] == 'note'
            ? 'Replied to a note'
            : 'Replied to a flick';
      }
    } catch (_) {}
    return 'Replied';
  }
  if (trimmed.startsWith('FYMUS:')) return 'Sent a song';
  if (trimmed.startsWith('FYGIF:')) return 'Sent a GIF';
  if (trimmed.startsWith('FYSTK:') || trimmed.startsWith('FY_STICKER:')) {
    return 'Sent a sticker';
  }
  if (trimmed.startsWith('FYMEDIA:')) {
    if (trimmed.contains('"voice"') || trimmed.contains('"audio"')) {
      return 'Sent a voice note';
    }
    if (trimmed.contains('"video"')) return 'Sent a video';
    return 'Sent a photo';
  }
  return trimmed;
}

Future<String?> _readStoredUserId(String jwt) async {
  try {
    final parts = jwt.split('.');
    if (parts.length < 2) return null;
    final payload = parts[1].padRight((parts[1].length + 3) ~/ 4 * 4, '=');
    final decoded = jsonDecode(utf8.decode(base64Url.decode(payload)));
    if (decoded is Map<String, dynamic>) {
      return decoded['sub'] as String?;
    }
  } catch (_) {}
  return null;
}

Future<bool> _isChatMuted(String chatId) async {
  try {
    final states = await LocalDb.instance.getChatStates();
    final row = states[chatId];
    return row != null && (row['is_muted'] as int? ?? 0) == 1;
  } catch (_) {
    return false;
  }
}

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await Firebase.initializeApp();
  } catch (_) {}

  final data = message.data;
  final type = data['type']?.toString();
  if (kCallPushTypes.contains(type)) {
    await callFirebaseBackgroundHandler(message);
    return;
  }
  if (type == 'p2p_state' || type == 'p2p_invite') {
    await p2pFirebaseBackgroundHandler(message);
    return;
  }
  if (type == 'social_notification') {
    final title = data['title']?.toString() ?? 'Flexiyo';
    final body = data['body']?.toString() ?? 'New activity';
    final idSeed =
        '${data['notifType'] ?? 'social'}_${data['entityId'] ?? data['actorId'] ?? DateTime.now().millisecondsSinceEpoch}';
    await LocalNotificationsService.instance.ensureInitialized(
      onBackgroundResponse: notificationActionBackgroundHandler,
    );
    await LocalNotificationsService.instance.showSocialNotification(
      idSeed: idSeed,
      title: title,
      body: body,
      avatarUrl:
          data['actorAvatarUrl']?.toString() ?? data['avatarUrl']?.toString(),
      data: Map<String, dynamic>.from(data),
    );
    return;
  }
  if (type != 'chat_message') return;

  final chatId = data['chatId']?.toString() ?? '';
  final messageId = data['messageId']?.toString() ?? '';
  final senderId = data['senderId']?.toString() ?? '';
  final senderName = data['senderName']?.toString() ?? 'New message';
  if (chatId.isEmpty) return;

  final prefs = await SharedPreferences.getInstance();
  final receiveMode = prefs.getString(_receiveNotifKey) ?? 'everyone';
  if (receiveMode == 'disabled') return;
  if (await _isChatMuted(chatId)) return;

  final localShowContent = prefs.getString(_showContentNotifKey) ?? 'everyone';
  final remoteShowContent = data['showContent'] != '0';
  final showContent = localShowContent != 'disabled' && remoteShowContent;

  String body = 'New message';
  if (showContent) {
    final ciphertext = data['ciphertext']?.toString();
    final nonce = data['nonce']?.toString();
    final authTag = data['authTag']?.toString();
    final keyEpoch = int.tryParse(data['keyEpoch']?.toString() ?? '');
    if (ciphertext != null &&
        nonce != null &&
        authTag != null &&
        keyEpoch != null &&
        messageId.isNotEmpty) {
      try {
        final token = await SecureKeys.instance.getJwt();
        final userId = token != null ? await _readStoredUserId(token) : null;
        if (userId != null && userId.isNotEmpty) {
          final store = LocalChatKeyStore(SecureKeys.instance);
          final api = ApiService(SecureKeys.instance);
          final crypto = ChatCryptoService(api: api, store: store);
          final plaintext = await crypto.decryptMessage(
            userId: userId,
            chatId: chatId,
            messageId: messageId,
            keyEpoch: keyEpoch,
            ciphertext: ciphertext,
            nonce: nonce,
            authTag: authTag,
          );
          body = formatNotificationPreview(plaintext);
        }
      } catch (_) {
        body = 'New message';
      }
    }
  }

  await LocalNotificationsService.instance.ensureInitialized(
    onBackgroundResponse: notificationActionBackgroundHandler,
  );
  await LocalNotificationsService.instance.showChatMessageNotification(
    chatId: chatId,
    messageId: messageId,
    senderId: senderId,
    title: senderName,
    body: body,
    showContent: showContent,
    avatarUrl: data['groupAvatarUrl']?.toString() ??
        data['avatarUrl']?.toString() ??
        data['senderAvatarUrl']?.toString(),
  );
}

@pragma('vm:entry-point')
Future<void> notificationActionBackgroundHandler(
  NotificationResponse response,
) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  WidgetsFlutterBinding.ensureInitialized();
  final payloadRaw = response.payload;
  if (payloadRaw == null || payloadRaw.isEmpty) return;

  Map<String, dynamic> payload;
  try {
    final decoded = jsonDecode(payloadRaw);
    if (decoded is! Map<String, dynamic>) return;
    payload = decoded;
  } catch (_) {
    return;
  }

  final chatId = payload['chatId'] as String?;
  final messageId = payload['messageId'] as String?;
  final senderId = payload['senderId'] as String?;
  if (chatId == null || chatId.isEmpty) return;

  final token = await SecureKeys.instance.getJwt();
  if (token == null || token.isEmpty) return;
  final userId = await _readStoredUserId(token);
  if (userId == null || userId.isEmpty) return;

  final api = ApiService(SecureKeys.instance);

  try {
    if (response.actionId == 'like' &&
        messageId != null &&
        messageId.isNotEmpty) {
      await api.sendReaction(chatId, messageId, '❤️');
      await LocalNotificationsService.instance.ensureInitialized(
        onBackgroundResponse: notificationActionBackgroundHandler,
      );
      await LocalNotificationsService.instance.cancelChatNotification(chatId);
    } else if (response.actionId == 'reply') {
      final replyText = response.input?.trim() ?? '';
      if (replyText.isNotEmpty && senderId != null && senderId.isNotEmpty) {
        final store = LocalChatKeyStore(SecureKeys.instance);
        final crypto = ChatCryptoService(api: api, store: store);
        final newMessageId = const Uuid().v4();
        final encrypted = await crypto.encryptMessage(
          chatId: chatId,
          messageId: newMessageId,
          myUserId: userId,
          peerUserId: senderId,
          plaintext: replyText,
        );
        await api.sendMessageV2(
          chatId,
          id: newMessageId,
          recipientId: senderId,
          replyToId: messageId,
          envelope: encrypted,
        );
        await LocalNotificationsService.instance.ensureInitialized(
          onBackgroundResponse: notificationActionBackgroundHandler,
        );
        await LocalNotificationsService.instance.cancelChatNotification(chatId);
      }
    }
  } catch (err) {
    debugPrint('[NotifAction] ${response.actionId} failed: $err');
  }
}
