import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

class CallWebNotifier {
  CallWebNotifier._();

  static web.Notification? _active;

  static bool get _supported {
    try {
      return web.window.has('Notification') &&
          web.Notification.permission == 'granted';
    } catch (_) {
      return false;
    }
  }

  static void showIncoming({
    required String callId,
    required String callerUsername,
    required bool isVideo,
    String callerAvatarUrl = '',
  }) {
    if (!_supported) return;
    dismiss();
    try {
      final options = web.NotificationOptions(
        body: callerUsername,
        icon: callerAvatarUrl.isNotEmpty
            ? callerAvatarUrl
            : '/icons/Icon-192.png',
        tag: 'call:$callId',
        requireInteraction: true,
      );
      _active = web.Notification(
        isVideo ? 'Incoming video call' : 'Incoming call',
        options,
      );
    } catch (_) {}
  }

  static void showOngoing({
    required String callId,
    required String peerName,
    required bool isVideo,
    required bool isRinging,
    required bool isMuted,
    String peerAvatarUrl = '',
  }) {
    if (!_supported) return;
    try {
      final status = isRinging
          ? 'Ringing...'
          : isVideo
              ? 'Video call in progress'
              : 'Audio call in progress';
      final muteState = isMuted ? ' (Muted)' : '';
      final options = web.NotificationOptions(
        body: '$status$muteState',
        icon: peerAvatarUrl.isNotEmpty ? peerAvatarUrl : '/icons/Icon-192.png',
        tag: 'call:$callId',
        requireInteraction: true,
        silent: true,
      );
      _active = web.Notification(peerName, options);
    } catch (_) {}
  }

  static void showMissed({
    required String callId,
    required String callerUsername,
    required bool isVideo,
    String callerAvatarUrl = '',
  }) {
    if (!_supported) return;
    dismiss();
    try {
      final options = web.NotificationOptions(
        body: callerUsername,
        icon: callerAvatarUrl.isNotEmpty
            ? callerAvatarUrl
            : '/icons/Icon-192.png',
        tag: 'call:$callId',
        requireInteraction: true,
      );
      _active = web.Notification(
        isVideo ? 'Missed video call' : 'Missed audio call',
        options,
      );
    } catch (_) {}
  }

  static void dismiss() {
    try {
      _active?.close();
    } catch (_) {}
    _active = null;
  }
}
