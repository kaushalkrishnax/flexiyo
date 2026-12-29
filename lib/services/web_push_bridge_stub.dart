class WebPushBridge {
  WebPushBridge._();

  static bool get isSupported => false;
  static String get permissionState => 'denied';

  static Future<String> requestPermission() async => 'denied';
  static Future<String?> subscribe(String vapidPublicKey) async => null;
  static Future<String?> currentSubscriptionJson() async => null;
  static Future<bool> unsubscribe() async => false;
  static void listenNotificationClicks(
    void Function(String path, Map<String, dynamic> data) onOpen,
  ) {}
}
