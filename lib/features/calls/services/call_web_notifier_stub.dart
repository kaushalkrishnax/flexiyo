class CallWebNotifier {
  CallWebNotifier._();

  static void showIncoming({
    required String callId,
    required String callerUsername,
    required bool isVideo,
    String callerAvatarUrl = '',
  }) {}

  static void showOngoing({
    required String callId,
    required String peerName,
    required bool isVideo,
    required bool isRinging,
    required bool isMuted,
    String peerAvatarUrl = '',
  }) {}

  static void showMissed({
    required String callId,
    required String callerUsername,
    required bool isVideo,
    String callerAvatarUrl = '',
  }) {}

  static void dismiss() {}
}
