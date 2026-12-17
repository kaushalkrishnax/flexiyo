import 'dart:async';

import 'package:flexiyo/app/app.dart';
import 'package:flexiyo/app/router.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:rive/rive.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RiveNative.init();
  usePathUrlStrategy();
  // On Web, avoid blocking first frame on sqlite3.wasm download; LocalDb.db awaits lazily.
  if (kIsWeb) {
    unawaited(LocalDb.instance.initialize());
  } else {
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
