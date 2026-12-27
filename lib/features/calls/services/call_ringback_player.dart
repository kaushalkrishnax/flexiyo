import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

// Loops the outgoing caller ringback audio seamlessly with its built in loop gap.
class CallRingbackPlayer {
  CallRingbackPlayer._();

  static final CallRingbackPlayer instance = CallRingbackPlayer._();

  static const String _assetPath = 'audio/call_ringing.mp3';

  AudioPlayer? _player;
  bool _active = false;

  Future<void> start() async {
    if (_active) return;
    _active = true;
    try {
      final player = _player ??= AudioPlayer();
      await player.setReleaseMode(ReleaseMode.loop);
      await player.play(AssetSource(_assetPath));
    } catch (_) {}
  }

  Future<void> stop() async {
    _active = false;
    try {
      await _player?.stop();
    } catch (_) {}
  }
}
