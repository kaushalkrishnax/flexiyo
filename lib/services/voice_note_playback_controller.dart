import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:dio/dio.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/services/local_notifications_service.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flutter/foundation.dart';

class VoiceNotePlaybackState {
  const VoiceNotePlaybackState({
    this.messageId,
    this.chatId,
    this.mediaId,
    this.speakerName,
    this.speakerAvatarUrl,
    this.isPlaying = false,
    this.isPaused = false,
    this.isPreparing = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.speed = 1.0,
    this.error,
  });

  final String? messageId;
  final String? chatId;
  final String? mediaId;
  final String? speakerName;
  final String? speakerAvatarUrl;
  final bool isPlaying;
  final bool isPaused;
  final bool isPreparing;
  final Duration position;
  final Duration duration;
  final double speed;
  final String? error;

  VoiceNotePlaybackState copyWith({
    String? messageId,
    String? chatId,
    String? mediaId,
    String? speakerName,
    String? speakerAvatarUrl,
    bool? isPlaying,
    bool? isPaused,
    bool? isPreparing,
    Duration? position,
    Duration? duration,
    double? speed,
    String? error,
    bool clearError = false,
    bool clearActive = false,
  }) {
    if (clearActive) {
      return VoiceNotePlaybackState(speed: speed ?? this.speed);
    }
    return VoiceNotePlaybackState(
      messageId: messageId ?? this.messageId,
      chatId: chatId ?? this.chatId,
      mediaId: mediaId ?? this.mediaId,
      speakerName: speakerName ?? this.speakerName,
      speakerAvatarUrl: speakerAvatarUrl ?? this.speakerAvatarUrl,
      isPlaying: isPlaying ?? this.isPlaying,
      isPaused: isPaused ?? this.isPaused,
      isPreparing: isPreparing ?? this.isPreparing,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      speed: speed ?? this.speed,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class VoiceNotePlaybackController {
  VoiceNotePlaybackController._() {
    _player.onPlayerComplete.listen((_) {
      unawaited(LocalNotificationsService.instance.cancelVoiceNotePlayback());
      final onComplete = _activeViewLimitedCallback;
      _activeViewLimitedCallback = null;
      _cachedAvatarBytes = null;
      _cachedAvatarUrl = null;
      onComplete?.call();
      state.value = state.value.copyWith(clearActive: true);
    });
    _player.onPositionChanged.listen((pos) {
      final cur = state.value;
      if (cur.messageId == null) return;
      state.value = cur.copyWith(position: pos);
      final now = DateTime.now();
      if (cur.isPlaying &&
          now.difference(_lastNotifUpdate).inMilliseconds >= 500) {
        _lastNotifUpdate = now;
        unawaited(_pushNotification(cur.copyWith(position: pos)));
      }
    });
    _player.onDurationChanged.listen((dur) {
      final cur = state.value;
      if (cur.messageId == null || dur <= Duration.zero) return;
      state.value = cur.copyWith(duration: dur);
    });
  }

  static final VoiceNotePlaybackController instance =
      VoiceNotePlaybackController._();

  static const List<double> speedOptions = [1.0, 1.5, 2.0];

  final AudioPlayer _player = AudioPlayer();
  final ValueNotifier<VoiceNotePlaybackState> state =
      ValueNotifier<VoiceNotePlaybackState>(const VoiceNotePlaybackState());

  DateTime _lastNotifUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  VoidCallback? _activeViewLimitedCallback;
  String? _cachedAvatarUrl;
  Uint8List? _cachedAvatarBytes;
  int _playSeq = 0;

  Future<Uint8List?> _loadAvatarBytes(String? url) async {
    if (url == null || url.isEmpty || kIsWeb) return null;
    if (_cachedAvatarUrl == url && _cachedAvatarBytes != null) {
      return _cachedAvatarBytes;
    }
    try {
      final resp = await Dio().get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 4),
        ),
      );
      final data = resp.data;
      if (data == null || data.isEmpty) return null;
      final bytes = Uint8List.fromList(data);
      _cachedAvatarUrl = url;
      _cachedAvatarBytes = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pushNotification(VoiceNotePlaybackState s) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (s.messageId == null || s.chatId == null) return;
    final avatarBytes = await _loadAvatarBytes(s.speakerAvatarUrl);
    final label = (s.speakerName != null && s.speakerName!.trim().isNotEmpty)
        ? s.speakerName!.trim()
        : 'User';
    final maxMs = s.duration.inMilliseconds;
    final curMs = s.position.inMilliseconds.clamp(0, maxMs > 0 ? maxMs : 1);
    await LocalNotificationsService.instance.showVoiceNotePlayback(
      title: 'Voice note from $label',
      progress: curMs,
      maxProgress: maxMs > 0 ? maxMs : 1,
      chatId: s.chatId!,
      messageId: s.messageId!,
      avatarBytes: avatarBytes,
    );
  }

  Future<void> toggle({
    required Message message,
    required MediaService mediaService,
    required bool isMine,
    String? speakerName,
    String? speakerAvatarUrl,
    VoidCallback? onLimitedComplete,
  }) async {
    final ref = message.mediaRef;
    if (ref == null) return;
    final cur = state.value;

    if (cur.messageId == message.id) {
      if (cur.isPlaying) {
        await _player.pause();
        state.value = cur.copyWith(isPlaying: false, isPaused: true);
        return;
      }
      if (cur.isPaused && _player.source != null) {
        await _player.setPlaybackRate(cur.speed);
        await _player.resume();
        final next = cur.copyWith(isPlaying: true, isPaused: false);
        state.value = next;
        unawaited(_pushNotification(next));
        return;
      }
    }

    final seq = ++_playSeq;
    _activeViewLimitedCallback = onLimitedComplete;
    try {
      await _player.stop();
      if (seq != _playSeq) return;
      state.value = VoiceNotePlaybackState(
        messageId: message.id,
        chatId: message.chatId,
        mediaId: ref.id,
        speakerName: speakerName,
        speakerAvatarUrl: speakerAvatarUrl,
        isPreparing: true,
        duration: Duration(milliseconds: ref.durationMs ?? 0),
        speed: cur.speed,
      );

      if (kIsWeb) {
        final bytes = await mediaService.fetchAndDecrypt(ref);
        if (seq != _playSeq) return;
        await _player.play(BytesSource(bytes, mimeType: ref.mimeType));
      } else {
        final file = await mediaService.ensureCachedFile(ref);
        if (seq != _playSeq) return;
        await _player.play(
          DeviceFileSource(file.path, mimeType: ref.mimeType),
        );
      }
      await _player.setPlaybackRate(cur.speed);
      if (seq != _playSeq) return;

      final next = state.value.copyWith(
        isPreparing: false,
        isPlaying: true,
        isPaused: false,
        clearError: true,
      );
      state.value = next;
      unawaited(_pushNotification(next));
    } catch (_) {
      if (seq == _playSeq) {
        state.value = state.value.copyWith(
          isPreparing: false,
          isPlaying: false,
          isPaused: false,
          error: 'Playback failed',
        );
      }
    }
  }

  Future<void> seek(String messageId, Duration target) async {
    final cur = state.value;
    if (cur.messageId != messageId || (!cur.isPlaying && !cur.isPaused)) {
      return;
    }
    final maxMs = cur.duration.inMilliseconds;
    final clamped = maxMs > 0
        ? Duration(milliseconds: target.inMilliseconds.clamp(0, maxMs))
        : target;
    await _player.seek(clamped);
    final next = cur.copyWith(position: clamped);
    state.value = next;
    if (next.isPlaying) {
      unawaited(_pushNotification(next));
    }
  }

  Future<void> cycleSpeed() async {
    final cur = state.value;
    final idx = speedOptions.indexOf(cur.speed);
    final nextSpeed = speedOptions[(idx + 1) % speedOptions.length];
    state.value = cur.copyWith(speed: nextSpeed);
    if (cur.messageId != null && (cur.isPlaying || cur.isPaused)) {
      try {
        await _player.setPlaybackRate(nextSpeed);
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    _playSeq++;
    _activeViewLimitedCallback = null;
    await LocalNotificationsService.instance.cancelVoiceNotePlayback();
    try {
      await _player.stop();
    } catch (_) {}
    state.value = state.value.copyWith(clearActive: true);
  }
}
