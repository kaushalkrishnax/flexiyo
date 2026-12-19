import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

class WebPushBridge {
  WebPushBridge._();

  static bool _listenerAttached = false;

  static bool get isSupported {
    try {
      final nav = web.window.navigator;
      return web.window.has('Notification') &&
          web.window.has('PushManager') &&
          nav.has('serviceWorker');
    } catch (_) {
      return false;
    }
  }

  static String get permissionState {
    if (!isSupported) return 'denied';
    try {
      return web.Notification.permission;
    } catch (_) {
      return 'default';
    }
  }

  static Future<web.ServiceWorkerRegistration?> _registerWorker() async {
    final sw = web.window.navigator.serviceWorker;
    return sw.register('/push_sw.js'.toJS).toDart;
  }

  static List<int> _urlBase64ToBytes(String base64String) {
    final padding = '=' * ((4 - base64String.length % 4) % 4);
    final normalized =
        (base64String + padding).replaceAll('-', '+').replaceAll('_', '/');
    return base64Decode(normalized);
  }

  static Future<String?> subscribe(String vapidPublicKey) async {
    if (!isSupported) return null;
    final perm = await web.Notification.requestPermission().toDart;
    if (perm.toDart != 'granted') return null;

    final reg = await _registerWorker();
    if (reg == null) return null;

    final existing = await reg.pushManager.getSubscription().toDart;
    if (existing != null) {
      return jsonEncode(existing.toJSON().dartify());
    }

    final keyBytes = Uint8List.fromList(_urlBase64ToBytes(vapidPublicKey));
    final options = web.PushSubscriptionOptionsInit(
      userVisibleOnly: true,
      applicationServerKey: keyBytes.toJS,
    );
    final sub = await reg.pushManager.subscribe(options).toDart;
    return jsonEncode(sub.toJSON().dartify());
  }

  static Future<String?> currentSubscriptionJson() async {
    if (!isSupported) return null;
    try {
      final reg = await web.window.navigator.serviceWorker
          .getRegistration('/push_sw.js')
          .toDart;
      if (reg == null) return null;
      final sub = await reg.pushManager.getSubscription().toDart;
      if (sub == null) return null;
      return jsonEncode(sub.toJSON().dartify());
    } catch (_) {
      return null;
    }
  }

  static Future<bool> unsubscribe() async {
    if (!isSupported) return false;
    try {
      final reg = await web.window.navigator.serviceWorker
          .getRegistration('/push_sw.js')
          .toDart;
      if (reg == null) return false;
      final sub = await reg.pushManager.getSubscription().toDart;
      if (sub == null) return false;
      final ok = await sub.unsubscribe().toDart;
      return ok.toDart;
    } catch (_) {
      return false;
    }
  }

  static void listenNotificationClicks(
    void Function(String path, Map<String, dynamic> data) onOpen,
  ) {
    if (!isSupported || _listenerAttached) return;
    _listenerAttached = true;
    web.window.navigator.serviceWorker.addEventListener(
      'message',
      ((web.Event event) {
        final msgEvent = event as web.MessageEvent;
        final raw = msgEvent.data?.dartify();
        if (raw is! Map) return;
        if (raw['type'] != 'open_notification') return;
        final path = raw['path'];
        if (path is! String || path.isEmpty) return;
        final data = raw['data'] is Map
            ? Map<String, dynamic>.from(raw['data'] as Map)
            : <String, dynamic>{};
        onOpen(path, data);
      }).toJS,
    );
  }
}
