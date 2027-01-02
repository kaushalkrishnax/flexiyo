// Application wide constants for Flexiyo.
class AppConstants {
  AppConstants._();

  static const String appEnv = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'prod',
  );

  static const bool isDev = appEnv == 'dev';

  static const String productionApiUrl = 'https://api.flexiyo.kkrx.dev';
  static const String devApiUrl = 'https://api-dev.flexiyo.kkrx.dev';

  static const String appBaseUrl = String.fromEnvironment(
    'APP_BASE_URL',
    defaultValue:
        isDev ? 'https://main.flexiyo.pages.dev' : 'https://flexiyo.kkrx.dev',
  );

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: isDev ? devApiUrl : productionApiUrl,
  );

  static const String appName = 'Flexiyo';
  static const String klipyApiKey = String.fromEnvironment('KLIPY_API_KEY');
  static const int maxMessageLength = 4000;

  // Disappearing timer options in seconds. 1 means immediately after read.
  static const List<int> disappearingTimerOptions = [
    0,
    3600,
    21600,
    86400,
    604800,
  ];

  static const int defaultDeviceId = 1;
  static const String dbName = 'flexiyo.db';
  static const int dbVersion = 1;
}
