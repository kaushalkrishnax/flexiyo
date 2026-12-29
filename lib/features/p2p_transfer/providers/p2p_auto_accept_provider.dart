import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum P2pAutoAcceptMode { off, friendsOnly }

@immutable
class P2pAutoAcceptSettings {
  const P2pAutoAcceptSettings({
    this.mode = P2pAutoAcceptMode.off,
    this.maxFileSizeBytes = 100 * 1024 * 1024,
    this.wifiOnly = true,
  });

  final P2pAutoAcceptMode mode;
  final int? maxFileSizeBytes;
  final bool wifiOnly;

  P2pAutoAcceptSettings copyWith({
    P2pAutoAcceptMode? mode,
    int? maxFileSizeBytes,
    bool clearMaxFileSize = false,
    bool? wifiOnly,
  }) {
    return P2pAutoAcceptSettings(
      mode: mode ?? this.mode,
      maxFileSizeBytes:
          clearMaxFileSize ? null : (maxFileSizeBytes ?? this.maxFileSizeBytes),
      wifiOnly: wifiOnly ?? this.wifiOnly,
    );
  }

  static const String _kMode = 'flexiyo.p2p.auto.mode';
  static const String _kMaxSize = 'flexiyo.p2p.auto.max_size_bytes';
  static const String _kWifiOnly = 'flexiyo.p2p.auto.wifi_only';

  static Future<P2pAutoAcceptSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final rawMode = prefs.getString(_kMode);
    final mode = rawMode == 'friendsOnly'
        ? P2pAutoAcceptMode.friendsOnly
        : P2pAutoAcceptMode.off;
    final hasMaxSize = prefs.containsKey(_kMaxSize);
    final rawMaxSize = hasMaxSize ? prefs.getInt(_kMaxSize) : 100 * 1024 * 1024;
    final wifiOnly = prefs.getBool(_kWifiOnly) ?? true;

    return P2pAutoAcceptSettings(
      mode: mode,
      maxFileSizeBytes: rawMaxSize == -1 ? null : rawMaxSize,
      wifiOnly: wifiOnly,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kMode, mode.name);
    await prefs.setInt(_kMaxSize, maxFileSizeBytes ?? -1);
    await prefs.setBool(_kWifiOnly, wifiOnly);
  }
}

class P2pAutoAcceptController extends Notifier<P2pAutoAcceptSettings> {
  @override
  P2pAutoAcceptSettings build() {
    Future<void>.microtask(_hydrate);
    return const P2pAutoAcceptSettings();
  }

  Future<void> _hydrate() async {
    final loaded = await P2pAutoAcceptSettings.load();
    if (ref.mounted) state = loaded;
  }

  Future<void> update(P2pAutoAcceptSettings next) async {
    state = next;
    await next.save();
  }
}

final p2pAutoAcceptProvider =
    NotifierProvider<P2pAutoAcceptController, P2pAutoAcceptSettings>(
  P2pAutoAcceptController.new,
);
