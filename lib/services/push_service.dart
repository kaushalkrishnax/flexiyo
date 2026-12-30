import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flexiyo/features/calls/services/call_background_handler.dart';
import 'package:flexiyo/services/local_notifications_service.dart';
import 'package:flexiyo/services/web_push_bridge.dart';
import 'package:flutter/foundation.dart';

// FCM covers offline push delivery while realtime chat uses WebSockets. Android only until iOS Firebase registration and APNs keys are added.
class PushService {
  PushService._();

  static bool _firebaseReady = false;
  static bool _refreshListenerAttached = false;
  static bool _tapListenerAttached = false;
  static bool _foregroundListenerAttached = false;
  static bool _initialMessageChecked = false;

  static void Function(String chatId)? onChatOpened;
  static void Function(Map<String, dynamic> data)? onSocialNotificationOpened;
  static void Function(String chatId, String title, String body)?
      onForegroundMessage;
  static void Function(Map<String, dynamic> data)? onCallDataMessage;

  static void _handleNotificationTap(RemoteMessage message) {
    final type = message.data['type']?.toString() ?? '';
    if (type == 'social_notification') {
      onSocialNotificationOpened?.call(Map<String, dynamic>.from(message.data));
      return;
    }
    final chatId = message.data['chatId'];
    if (chatId is String && chatId.isNotEmpty) {
      onChatOpened?.call(chatId);
    }
  }

  static bool get shouldPromptWebPermission =>
      kIsWeb &&
      WebPushBridge.isSupported &&
      WebPushBridge.permissionState == 'default';

  static Future<String> requestWebPermissionAndSubscribe({
    required Future<void> Function(String token, String platform) register,
    Future<String?> Function()? getVapidPublicKey,
  }) async {
    if (!kIsWeb || !WebPushBridge.isSupported) return 'denied';
    final perm = await WebPushBridge.requestPermission();
    if (perm != 'granted') return perm;
    try {
      final publicKey = await getVapidPublicKey?.call();
      if (publicKey != null && publicKey.trim().isNotEmpty) {
        final subJson = await WebPushBridge.subscribe(publicKey.trim());
        if (subJson != null && subJson.isNotEmpty) {
          await register(subJson, 'web');
        }
      }
    } catch (err) {
      debugPrint('[WebPush] subscribe after permission failed: $err');
    }
    return perm;
  }

  static Future<void> init({
    required Future<void> Function(String token, String platform) register,
    Future<String?> Function()? getVapidPublicKey,
  }) async {
    if (kIsWeb) {
      if (!WebPushBridge.isSupported) return;
      WebPushBridge.listenNotificationClicks((path, data) {
        final type = data['type']?.toString() ?? '';
        if (kCallPushTypes.contains(type)) {
          onCallDataMessage?.call(Map<String, dynamic>.from(data));
          return;
        }
        if (type == 'social_notification') {
          onSocialNotificationOpened?.call(Map<String, dynamic>.from(data));
          return;
        }
        final chatId = data['chatId'];
        if (chatId is String && chatId.isNotEmpty) {
          onChatOpened?.call(chatId);
        }
      });
      if (WebPushBridge.permissionState == 'denied') return;
      try {
        final publicKey = await getVapidPublicKey?.call();
        if (publicKey == null || publicKey.trim().isEmpty) {
          debugPrint('[WebPush] Missing VAPID public key from API');
          return;
        }
        final subJson = await WebPushBridge.subscribe(publicKey.trim());
        if (subJson != null && subJson.isNotEmpty) {
          await register(subJson, 'web');
        }
      } catch (err) {
        debugPrint('[WebPush] init failed: $err');
      }
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.android) return;

    if (!_firebaseReady) {
      try {
        await Firebase.initializeApp();
        _firebaseReady = true;
      } catch (_) {
        return; // Missing config / Play Services: stay silent.
      }
    }

    try {
      final messaging = FirebaseMessaging.instance;
      // Android 13+ asks the user once; below that this resolves granted.
      await messaging.requestPermission();

      // Backend uses FCM HTTP v1 with registration tokens.
      // ignore: deprecated_member_use
      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        try {
          await register(token, 'android');
        } catch (_) {
          // Retried on the next sign in or app start.
        }
      }

      if (!_tapListenerAttached) {
        _tapListenerAttached = true;
        // Taps that arrive while the app is running in the background.
        FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);
      }

      if (!_foregroundListenerAttached) {
        _foregroundListenerAttached = true;
        FirebaseMessaging.onMessage.listen((message) {
          final type = message.data['type']?.toString() ?? '';
          if (kCallPushTypes.contains(type)) {
            onCallDataMessage?.call(
              Map<String, dynamic>.from(message.data),
            );
            return;
          }
          if (type == 'social_notification') {
            final title = message.data['title']?.toString() ?? 'Flexiyo';
            final body = message.data['body']?.toString() ?? 'New activity';
            final idSeed =
                '${message.data['notifType'] ?? 'social'}_${message.data['entityId'] ?? message.data['actorId'] ?? DateTime.now().millisecondsSinceEpoch}';
            LocalNotificationsService.instance.showSocialNotification(
              idSeed: idSeed,
              title: title,
              body: body,
              data: Map<String, dynamic>.from(message.data),
            );
            return;
          }
          final chatId = message.data['chatId'];
          if (chatId is! String || chatId.isEmpty) return;
          final title = message.notification?.title ?? 'New message';
          final body = message.notification?.body ?? 'Sent you a message';
          onForegroundMessage?.call(chatId, title, body);
        });
      }

      if (!_initialMessageChecked) {
        _initialMessageChecked = true;
        try {
          final initial = await messaging.getInitialMessage();
          if (initial != null) _handleNotificationTap(initial);
        } catch (_) {}
      }

      if (!_refreshListenerAttached) {
        _refreshListenerAttached = true;
        // ignore: deprecated_member_use
        messaging.onTokenRefresh.listen((refreshed) async {
          try {
            await register(refreshed, 'android');
          } catch (_) {}
        });
      }
    } catch (_) {}
  }

  static Future<void> dismissChatNotifications(String chatId) async {
    if (kIsWeb) return;
    await LocalNotificationsService.instance.dismissByTag(chatId);
  }

  static Future<void> dismissAllNotifications() async {
    if (kIsWeb) return;
    await LocalNotificationsService.instance.dismissAll();
  }

  static Future<void> unregister({
    required Future<void> Function(String token) unregister,
  }) async {
    if (kIsWeb) {
      try {
        final subJson = await WebPushBridge.currentSubscriptionJson();
        if (subJson != null && subJson.isNotEmpty) {
          await unregister(subJson);
        }
        await WebPushBridge.unsubscribe();
      } catch (_) {}
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      // ignore: deprecated_member_use
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null && token.isNotEmpty) {
        await unregister(token);
      }
    } catch (_) {}
  }
}
