import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class LocalNotificationsService {
  LocalNotificationsService._();

  static final LocalNotificationsService instance =
      LocalNotificationsService._();
  static const int mediaNotificationId = 9001;

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  Future<void>? _initFuture;

  Future<void> ensureInitialized() async {
    if (_initialized) return;
    _initFuture ??= () async {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_notification'),
        iOS: DarwinInitializationSettings(),
        macOS: DarwinInitializationSettings(),
        linux: LinuxInitializationSettings(
          defaultActionName: 'Open notification',
        ),
      );
      await _plugin.initialize(settings: settings);
      _initialized = true;
    }();
    await _initFuture;
  }

  Future<void> showMediaPlayback({
    required String title,
    required String subtitle,
  }) async {
    try {
      await ensureInitialized();
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'flexiyo_media_playback',
          'Media Playback',
          importance: Importance.low,
          priority: Priority.low,
          ongoing: true,
          onlyAlertOnce: true,
          silent: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: false,
          presentBadge: false,
          presentSound: false,
        ),
        macOS: DarwinNotificationDetails(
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
  }) async {
    try {
      await ensureInitialized();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'flexiyo_p2p_invites',
          'Direct File Requests',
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

  Future<void> dismissAll() async {
    try {
      await ensureInitialized();
      await _plugin.cancelAll();
    } catch (_) {}
  }
}
