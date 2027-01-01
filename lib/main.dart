import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flexiyo/app/app.dart';
import 'package:flexiyo/app/router.dart';
import 'package:flexiyo/services/background_message_handler.dart';
import 'package:flexiyo/services/cutout/ai_pack_service.dart';
import 'package:flexiyo/services/local_notifications_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:rive/rive.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RiveNative.init();
  usePathUrlStrategy();

  if (kIsWeb) {
    unawaited(LocalDb.instance.initialize());
  } else {
    if (defaultTargetPlatform == TargetPlatform.android) {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      unawaited(AiPackService.instance.initialize());
      unawaited(
        LocalNotificationsService.instance.ensureInitialized(
          onBackgroundResponse: notificationActionBackgroundHandler,
        ),
      );
    }
    await LocalDb.instance.initialize();
  }

  final prefs = await SharedPreferences.getInstance();
  final hasSession = prefs.getBool('flexiyo.has_session') ?? false;

  runApp(
    ProviderScope(
      overrides: [
        initialSessionProvider.overrideWithValue(hasSession),
      ],
      child: const FlexiyoApp(),
    ),
  );
}
