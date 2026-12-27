import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

// Loops the outgoing caller ringback audio seamlessly with its built in loop gap.
class CallRingbackPlayer {
  CallRingbackPlayer._();

  static final CallRingbackPlayer instance = CallRingbackPlayer._();

  static const String _ringbackAssetPath = 'audio/call_ringing.mp3';
  static const String _incomingAssetPath = 'audio/call_incoming.mp3';

  AudioPlayer? _player;
  String? _activeAsset;

  Future<void> start() => _playLoop(_ringbackAssetPath);

  Future<void> startIncoming() => _playLoop(_incomingAssetPath);

  Future<void> _playLoop(String assetPath) async {
    if (_activeAsset == assetPath) return;
    _activeAsset = assetPath;
    try {
      final player = _player ??= AudioPlayer();
      await player.stop();
      await player.setReleaseMode(ReleaseMode.loop);
      await player.play(AssetSource(assetPath));
    } catch (_) {}
  }

  Future<void> stop() async {
    _activeAsset = null;
    try {
      await _player?.stop();
    } catch (_) {}
  }
}
