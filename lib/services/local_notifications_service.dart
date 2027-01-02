import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flexiyo/core/theme/app_theme_preset.dart';
import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

class LocalNotificationsService {
  LocalNotificationsService._();

  static final LocalNotificationsService instance =
      LocalNotificationsService._();
  static const int mediaNotificationId = 9001;
  static const int voiceNoteNotificationId = 9002;
  static const int callFallbackNotificationId = 9003;

  static void Function(String chatId, String? messageId)?
      onVoiceNoteNotificationTap;
  static void Function(String chatId)? onChatNotificationTap;
  static void Function(Map<String, dynamic> data)? onSocialNotificationTap;
  static void Function(NotificationResponse response)?
      onBackgroundActionCallback;

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  Future<void>? _initFuture;
  String _notificationIcon = AppThemePreset.defaultPreset.notificationIcon;

  void setActiveNotificationIcon(String iconName) {
    _notificationIcon = iconName;
  }

  Future<String> _resolveNotificationIcon() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedId = prefs.getString('flexiyo.app_theme_preset');
      _notificationIcon = AppThemePreset.byId(savedId).notificationIcon;
    } catch (_) {}
    return _notificationIcon;
  }

  Future<void> ensureInitialized({
    DidReceiveBackgroundNotificationResponseCallback? onBackgroundResponse,
  }) async {
    if (_initialized) return;
    _initFuture ??= () async {
      final iconName = await _resolveNotificationIcon();
      final settings = InitializationSettings(
        android: AndroidInitializationSettings('@drawable/$iconName'),
        iOS: const DarwinInitializationSettings(),
        macOS: const DarwinInitializationSettings(),
        linux: const LinuxInitializationSettings(
          defaultActionName: 'Open notification',
        ),
      );
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: _handleResponse,
        onDidReceiveBackgroundNotificationResponse: onBackgroundResponse,
      );
      _initialized = true;
    }();
    await _initFuture;
  }

  Future<void> checkLaunchPayload() async {
    try {
      await ensureInitialized();
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp == true &&
          details?.notificationResponse != null) {
        _handleResponse(details!.notificationResponse!);
      }
    } catch (_) {}
  }

  void _handleResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    if (response.actionId != null && response.actionId!.isNotEmpty) {
      onBackgroundActionCallback?.call(response);
      return;
    }
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map<String, dynamic>) return;
      final type = decoded['type'] as String?;
      if (type == 'social_notification') {
        onSocialNotificationTap?.call(decoded);
        return;
      }
      final chatId = decoded['chatId'] as String?;
      final messageId = decoded['messageId'] as String?;
      if (chatId == null || chatId.isEmpty) return;
      if (type == 'voice_note') {
        onVoiceNoteNotificationTap?.call(chatId, messageId);
      } else {
        onChatNotificationTap?.call(chatId);
      }
    } catch (_) {}
  }

  Future<void> showVoiceNotePlayback({
    required String title,
    required int progress,
    required int maxProgress,
    required String chatId,
    required String messageId,
    Uint8List? avatarBytes,
  }) async {
    try {
      await ensureInitialized();
      final iconName = await _resolveNotificationIcon();
      final payload = jsonEncode({
        'type': 'voice_note',
        'chatId': chatId,
        'messageId': messageId,
      });
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'flexiyo_voice_notes',
          'Voice Note Playback',
          icon: iconName,
          importance: Importance.low,
          priority: Priority.low,
          ongoing: false,
          autoCancel: true,
          onlyAlertOnce: true,
          silent: true,
          color: FlexiyoColors.cyan,
          colorized: true,
          showProgress: true,
          maxProgress: maxProgress,
          progress: progress,
          largeIcon:
              avatarBytes != null ? ByteArrayAndroidBitmap(avatarBytes) : null,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: false,
          presentBadge: false,
          presentSound: false,
        ),
        macOS: const DarwinNotificationDetails(
          presentAlert: false,
          presentBadge: false,
          presentSound: false,
        ),
      );
      await _plugin.show(
        id: voiceNoteNotificationId,
        title: title,
        body: '',
        notificationDetails: details,
        payload: payload,
      );
    } catch (_) {}
  }

  Future<void> cancelVoiceNotePlayback() async {
    try {
      await ensureInitialized();
      await _plugin.cancel(id: voiceNoteNotificationId);
    } catch (_) {}
  }

  Future<void> showMediaPlayback({
    required String title,
    required String subtitle,
  }) async {
    try {
      await ensureInitialized();
      final iconName = await _resolveNotificationIcon();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'flexiyo_media_playback',
          'Media Playback',
          icon: iconName,
          importance: Importance.low,
          priority: Priority.low,
          ongoing: true,
          onlyAlertOnce: true,
          silent: true,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: false,
          presentBadge: false,
          presentSound: false,
        ),
        macOS: const DarwinNotificationDetails(
          presentAlert: false,
          presentBadge: false,
          presentSound: false,
        ),
      );
      await _plugin.show(
        id: mediaNotificationId,
        title: title,
        body: subtitle,
        notificationDetails: details,
      );
    } catch (_) {}
  }

  Future<ByteArrayAndroidBitmap?> _resolveAvatarBitmap({
    String? avatarUrl,
    required String fallbackName,
  }) async {
    if (kIsWeb) return null;
    final trimmedUrl = avatarUrl?.trim() ?? '';
    if (trimmedUrl.startsWith('http://') || trimmedUrl.startsWith('https://')) {
      HttpClient? client;
      try {
        client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
        final req = await client.getUrl(Uri.parse(trimmedUrl));
        final res = await req.close().timeout(const Duration(seconds: 3));
        if (res.statusCode == 200) {
          final chunks = <int>[];
          await for (final chunk in res) {
            chunks.addAll(chunk);
            if (chunks.length > 2 * 1024 * 1024) break;
          }
          if (chunks.isNotEmpty) {
            final decoded = img.decodeImage(Uint8List.fromList(chunks));
            if (decoded != null) {
              final cropped = img.copyResizeCropSquare(decoded, size: 128);
              final circular = _cropCircle(cropped);
              return ByteArrayAndroidBitmap(
                Uint8List.fromList(img.encodePng(circular)),
              );
            }
          }
        }
      } catch (_) {
      } finally {
        client?.close(force: true);
      }
    }

    try {
      final initialBytes = _buildInitialAvatarPng(fallbackName);
      return ByteArrayAndroidBitmap(initialBytes);
    } catch (_) {
      return null;
    }
  }

  img.Image _cropCircle(img.Image src) {
    final size = src.width;
    final r = size / 2.0;
    final rSq = r * r;
    final out = img.Image(width: size, height: size, numChannels: 4);
    for (var y = 0; y < size; y++) {
      final dy = y + 0.5 - r;
      for (var x = 0; x < size; x++) {
        final dx = x + 0.5 - r;
        if (dx * dx + dy * dy <= rSq) {
          out.setPixel(x, y, src.getPixel(x, y));
        }
      }
    }
    return out;
  }

  Uint8List _buildInitialAvatarPng(String name) {
    const size = 128;
    final trimmed = name.trim();
    final initial = trimmed.isNotEmpty
        ? trimmed.replaceFirst('@', '').substring(0, 1).toUpperCase()
        : '?';
    const palette = <List<int>>[
      [209, 29, 137],
      [0, 180, 216],
      [99, 102, 241],
      [16, 185, 129],
      [245, 158, 11],
      [239, 68, 68],
    ];
    final color = palette[trimmed.hashCode.abs() % palette.length];
    final canvas = img.Image(width: size, height: size, numChannels: 4);
    img.fillCircle(
      canvas,
      x: size ~/ 2,
      y: size ~/ 2,
      radius: size ~/ 2,
      color: img.ColorRgba8(color[0], color[1], color[2], 255),
    );
    img.drawString(
      canvas,
      initial,
      font: img.arial48,
      x: (size - 30) ~/ 2,
      y: (size - 48) ~/ 2,
      color: img.ColorRgba8(255, 255, 255, 255),
    );
    return Uint8List.fromList(img.encodePng(canvas));
  }

  Future<void> showChatMessageNotification({
    required String chatId,
    required String messageId,
    required String senderId,
    required String title,
    required String body,
    required bool showContent,
    String? avatarUrl,
    bool silent = false,
  }) async {
    try {
      await ensureInitialized();
      final iconName = await _resolveNotificationIcon();
      final largeIcon = await _resolveAvatarBitmap(
        avatarUrl: avatarUrl,
        fallbackName: title,
      );
      final payload = jsonEncode({
        'type': 'chat_message',
        'chatId': chatId,
        'messageId': messageId,
        'senderId': senderId,
      });
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'flexiyo_messages',
          'Messages',
          channelDescription: 'Incoming encrypted chat messages',
          icon: iconName,
          largeIcon: largeIcon,
          importance: Importance.high,
          priority: Priority.high,
          groupKey: 'flexiyo_chat_$chatId',
          tag: chatId,
          autoCancel: true,
          silent: silent,
          visibility: showContent
              ? NotificationVisibility.public
              : NotificationVisibility.private,
          actions: const [
            AndroidNotificationAction(
              'reply',
              'Reply',
              inputs: [AndroidNotificationActionInput(label: 'Reply')],
              showsUserInterface: false,
              cancelNotification: true,
            ),
            AndroidNotificationAction(
              'like',
              'Like',
              showsUserInterface: false,
              cancelNotification: true,
            ),
          ],
        ),
        iOS: const DarwinNotificationDetails(),
        macOS: const DarwinNotificationDetails(),
      );
      await _plugin.show(
        id: chatId.hashCode & 0x7fffffff,
        title: title,
        body: body,
        notificationDetails: details,
        payload: payload,
      );
    } catch (_) {}
  }

  Future<void> showSocialNotification({
    required String idSeed,
    required String title,
    required String body,
    required Map<String, dynamic> data,
    String? avatarUrl,
  }) async {
    try {
      await ensureInitialized();
      final iconName = await _resolveNotificationIcon();
      final largeIcon = await _resolveAvatarBitmap(
        avatarUrl: avatarUrl,
        fallbackName: title,
      );
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'flexiyo_social',
          'Social Notifications',
          channelDescription: 'Notes, flicks, and activity notifications',
          icon: iconName,
          largeIcon: largeIcon,
          importance: Importance.high,
          priority: Priority.high,
          autoCancel: true,
        ),
        iOS: const DarwinNotificationDetails(),
        macOS: const DarwinNotificationDetails(),
      );
      await _plugin.show(
        id: idSeed.hashCode & 0x7fffffff,
        title: title,
        body: body,
        notificationDetails: details,
        payload: jsonEncode(data),
      );
    } catch (_) {}
  }

  Future<void> cancelChatNotification(String chatId) async {
    try {
      await ensureInitialized();
      await _plugin.cancel(id: chatId.hashCode & 0x7fffffff, tag: chatId);
    } catch (_) {}
  }

  Future<void> cancelMediaPlayback() async {
    try {
      await ensureInitialized();
      await _plugin.cancel(id: mediaNotificationId);
    } catch (_) {}
  }

  Future<void> showP2pInvite({
    required String title,
    required String body,
    required String tag,
    String? avatarUrl,
  }) async {
    try {
      await ensureInitialized();
      final iconName = await _resolveNotificationIcon();
      final largeIcon = await _resolveAvatarBitmap(
        avatarUrl: avatarUrl,
        fallbackName: title,
      );
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'flexiyo_p2p_invites',
          'Direct File Requests',
          icon: iconName,
          largeIcon: largeIcon,
          importance: Importance.high,
          priority: Priority.high,
          tag: tag,
        ),
        iOS: const DarwinNotificationDetails(),
        macOS: const DarwinNotificationDetails(),
      );
      await _plugin.show(
        id: tag.hashCode & 0x7fffffff,
        title: title,
        body: body,
        notificationDetails: details,
        payload: jsonEncode({
          'type': 'p2p_invite',
          'chatId': tag,
        }),
      );
    } catch (_) {}
  }

  Future<void> dismissByTag(String tag) async {
    if (tag.isEmpty) return;
    try {
      await ensureInitialized();
      final active = await _plugin.getActiveNotifications();
      var matched = false;
      for (final n in active) {
        if (n.tag == tag && n.id != null) {
          matched = true;
          await _plugin.cancel(id: n.id!, tag: n.tag);
        }
      }
      if (!matched) {
        await _plugin.cancel(id: 0, tag: tag);
      }
    } catch (_) {}
  }

  Future<void> showIncomingCallFallback({
    required String callId,
    required String chatId,
    required String callerUsername,
    required bool isVideo,
  }) async {
    try {
      await ensureInitialized();
      final payload = jsonEncode({
        'type': 'call_invite',
        'callId': callId,
        'chatId': chatId,
        'callType': isVideo ? 'video' : 'voice',
        'callerUsername': callerUsername,
      });
      const details = NotificationDetails(
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
        macOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
        linux: LinuxNotificationDetails(
          urgency: LinuxNotificationUrgency.critical,
        ),
      );
      await _plugin.show(
        id: callFallbackNotificationId,
        title: '$callerUsername is calling',
        body: isVideo ? 'Incoming video call' : 'Incoming voice call',
        notificationDetails: details,
        payload: payload,
      );
    } catch (_) {}
  }

  Future<void> cancelIncomingCallFallback() async {
    try {
      await ensureInitialized();
      await _plugin.cancel(id: callFallbackNotificationId);
    } catch (_) {}
  }

  Future<void> dismissAll() async {
    try {
      await ensureInitialized();
      await _plugin.cancelAll();
    } catch (_) {}
  }
}
