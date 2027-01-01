import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:dio/dio.dart';
import 'package:flexiyo/services/music/itunes_audio_cache.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ItunesSearchFilter { artist, title }

class MusicTrackRef {
  const MusicTrackRef({
    this.provider = 'itunes',
    required this.trackId,
    required this.title,
    required this.artist,
    required this.coverUrl,
    required this.previewUrl,
    required this.storeUrl,
    required this.durationMs,
    this.isExplicit = false,
  });

  static const String messagePrefix = 'FYMUS:';

  final String provider;
  final String trackId;
  final String title;
  final String artist;
  final String coverUrl;
  final String previewUrl;
  final String storeUrl;
  final int durationMs;
  final bool isExplicit;

  String get durationLabel {
    final totalSec = (durationMs / 1000).round().clamp(0, 36000);
    final m = totalSec ~/ 60;
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Map<String, dynamic> toJson() => {
        'provider': provider,
        'track_id': trackId,
        'title': title,
        'artist': artist,
        'cover_url': coverUrl,
        'preview_url': previewUrl,
        'store_url': storeUrl,
        'duration_ms': durationMs,
        'is_explicit': isExplicit,
      };

  String toMessagePayload() => '$messagePrefix${jsonEncode(toJson())}';

  static MusicTrackRef? tryParseJsonMap(Map<String, dynamic> map) {
    final trackId = (map['track_id'] ?? map['trackId'])?.toString();
    final title = map['title']?.toString();
    final artist = map['artist']?.toString();
    final previewUrl = (map['preview_url'] ?? map['previewUrl'])?.toString();
    if (trackId == null ||
        trackId.isEmpty ||
        title == null ||
        title.isEmpty ||
        previewUrl == null ||
        previewUrl.isEmpty) {
      return null;
    }
    return MusicTrackRef(
      provider: map['provider']?.toString() ?? 'itunes',
      trackId: trackId,
      title: title,
      artist: artist ?? '',
      coverUrl: (map['cover_url'] ?? map['coverUrl'])?.toString() ?? '',
      previewUrl: previewUrl,
      storeUrl: (map['store_url'] ?? map['storeUrl'])?.toString() ?? '',
      durationMs:
          ((map['duration_ms'] ?? map['durationMs']) as num?)?.toInt() ?? 0,
      isExplicit: (map['is_explicit'] ?? map['isExplicit']) == true,
    );
  }

  static MusicTrackRef? tryParsePayload(String? text) {
    if (text == null) return null;
    final trimmed = text.trim();
    final String jsonPart;
    if (trimmed.startsWith(messagePrefix)) {
      jsonPart = trimmed.substring(messagePrefix.length);
    } else if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      jsonPart = trimmed;
    } else {
      return null;
    }
    try {
      final decoded = jsonDecode(jsonPart);
      if (decoded is! Map<String, dynamic>) return null;
      if (!trimmed.startsWith(messagePrefix) &&
          decoded['provider'] != 'itunes' &&
          !decoded.containsKey('preview_url')) {
        return null;
      }
      return tryParseJsonMap(decoded);
    } catch (_) {
      return null;
    }
  }
}

class ItunesMusicService {
  ItunesMusicService({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: 'https://itunes.apple.com',
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
            ));

  final Dio _dio;
  static const String _recentsKey = 'flexiyo.music_recents.v1';
  static const int _maxRecents = 20;

  Future<List<MusicTrackRef>> fetchTrending() async {
    try {
      final rssResp = await _dio.get<dynamic>('/in/rss/topsongs/limit=25/json');
      final dynamic rssData = rssResp.data is String
          ? jsonDecode(rssResp.data as String)
          : rssResp.data;
      if (rssData is Map<String, dynamic>) {
        final feed = rssData['feed'];
        final entries = feed is Map<String, dynamic> ? feed['entry'] : null;
        if (entries is List && entries.isNotEmpty) {
          final orderedIds = <String>[];
          for (final entry in entries) {
            if (entry is! Map<String, dynamic>) continue;
            final idObj = entry['id'];
            final attrs =
                idObj is Map<String, dynamic> ? idObj['attributes'] : null;
            final trackId = attrs is Map<String, dynamic>
                ? attrs['im:id']?.toString() ?? ''
                : '';
            if (trackId.isNotEmpty) orderedIds.add(trackId);
          }
          if (orderedIds.isNotEmpty) {
            final lookupResp = await _dio.get<dynamic>(
              '/lookup',
              queryParameters: {
                'id': orderedIds.join(','),
                'country': 'IN',
              },
            );
            final dynamic lookupData = lookupResp.data is String
                ? jsonDecode(lookupResp.data as String)
                : lookupResp.data;
            if (lookupData is Map<String, dynamic>) {
              final tracks = parseSearchResults(lookupData);
              if (tracks.isNotEmpty) {
                final byId = {for (final t in tracks) t.trackId: t};
                final ordered = <MusicTrackRef>[
                  for (final id in orderedIds)
                    if (byId.containsKey(id)) byId[id]!,
                ];
                if (ordered.isNotEmpty) return ordered;
              }
            }
          }
        }
      }
    } catch (_) {}
    return search('trending songs');
  }

  Future<List<MusicTrackRef>> search(
    String query, {
    ItunesSearchFilter? filter,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return fetchTrending();

    final resp = await _dio.get<dynamic>(
      '/search',
      queryParameters: {
        'term': trimmed,
        'media': 'music',
        'entity': 'song',
        'country': 'IN',
        'limit': 25,
        if (filter == ItunesSearchFilter.artist) 'attribute': 'artistTerm',
        if (filter == ItunesSearchFilter.title) 'attribute': 'songTerm',
      },
    );

    final dynamic rawData =
        resp.data is String ? jsonDecode(resp.data as String) : resp.data;
    if (rawData is! Map<String, dynamic>) return const [];
    return parseSearchResults(rawData);
  }

  @visibleForTesting
  static List<MusicTrackRef> parseSearchResults(Map<String, dynamic> root) {
    final results = root['results'];
    if (results is! List) return const [];
    final out = <MusicTrackRef>[];
    for (final item in results) {
      if (item is! Map<String, dynamic>) continue;
      final previewUrl = item['previewUrl']?.toString() ?? '';
      final trackName = item['trackName']?.toString() ?? '';
      if (previewUrl.isEmpty || trackName.isEmpty) continue;
      final rawArt = item['artworkUrl100']?.toString() ?? '';
      final hiResArt = rawArt.replaceAll('100x100bb', '600x600bb');
      out.add(MusicTrackRef(
        trackId: item['trackId']?.toString() ?? '',
        title: trackName,
        artist: item['artistName']?.toString() ?? '',
        coverUrl: hiResArt,
        previewUrl: previewUrl,
        storeUrl: item['trackViewUrl']?.toString() ?? '',
        durationMs: (item['trackTimeMillis'] as num?)?.toInt() ?? 0,
        isExplicit: item['trackExplicitness']?.toString() == 'explicit',
      ));
    }
    return out;
  }

  Future<List<MusicTrackRef>> loadRecents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_recentsKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      final out = <MusicTrackRef>[];
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        final parsed = MusicTrackRef.tryParseJsonMap(item);
        if (parsed != null) out.add(parsed);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> recordRecent(MusicTrackRef track) async {
    try {
      final existing = await loadRecents();
      final updated = [
        track,
        ...existing.where((t) => t.trackId != track.trackId),
      ].take(_maxRecents).toList();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _recentsKey,
        jsonEncode(updated.map((t) => t.toJson()).toList()),
      );
    } catch (_) {}
  }
}

class MusicPlaybackState {
  const MusicPlaybackState({
    this.trackId,
    this.isPlaying = false,
    this.isLoading = false,
  });

  final String? trackId;
  final bool isPlaying;
  final bool isLoading;

  bool get isActive => isPlaying || isLoading;
}

class MusicPlaybackController with WidgetsBindingObserver {
  MusicPlaybackController._() {
    WidgetsBinding.instance.addObserver(this);
    _player.onDurationChanged.listen((d) {
      if (d.inMilliseconds > 0) _durationMs = d.inMilliseconds;
    });
    _player.onPositionChanged.listen((p) {
      if (_durationMs > 0) {
        progress.value = (p.inMilliseconds / _durationMs).clamp(0.0, 1.0);
      }
    });
    _player.onPlayerStateChanged.listen((s) {
      final cur = state.value;
      if (s == PlayerState.completed || s == PlayerState.stopped) {
        if (cur.trackId != null && !cur.isLoading) {
          _syncNotification(playing: false);
          state.value = const MusicPlaybackState();
        }
      } else if (s == PlayerState.playing) {
        if (cur.trackId != null) {
          _syncNotification(playing: true);
          state.value = MusicPlaybackState(
            trackId: cur.trackId,
            isPlaying: true,
            isLoading: false,
          );
        }
      } else if (s == PlayerState.paused) {
        if (cur.trackId != null) {
          _syncNotification(playing: false);
          state.value = MusicPlaybackState(
            trackId: cur.trackId,
            isPlaying: false,
            isLoading: false,
          );
        }
      }
    });
  }

  static final MusicPlaybackController instance = MusicPlaybackController._();

  final AudioPlayer _player = AudioPlayer();
  final ValueNotifier<MusicPlaybackState> state =
      ValueNotifier<MusicPlaybackState>(const MusicPlaybackState());
  final ValueNotifier<double> progress = ValueNotifier<double>(0.0);
  int _durationMs = 0;
  int _playSeq = 0;

  void _syncNotification({required bool playing}) {}

  Future<void> playOrRestart(
    MusicTrackRef track, {
    bool showSystemNotification = false,
    bool loop = false,
  }) async {
    _durationMs = track.durationMs > 0 ? track.durationMs : 30000;
    progress.value = 0.0;
    final cur = state.value;
    if (cur.trackId == track.trackId && !cur.isLoading) {
      try {
        await _player
            .setReleaseMode(loop ? ReleaseMode.loop : ReleaseMode.stop);
        await _player.seek(Duration.zero);
        await _player.resume();
        _syncNotification(playing: true);
        state.value = MusicPlaybackState(
          trackId: track.trackId,
          isPlaying: true,
          isLoading: false,
        );
        return;
      } catch (_) {}
    }
    await _startTrack(track, loop: loop);
  }

  Future<void> togglePlay(
    MusicTrackRef track, {
    bool showSystemNotification = false,
  }) async {
    final cur = state.value;
    if (cur.trackId == track.trackId) {
      if (cur.isActive) {
        _playSeq++;
        _syncNotification(playing: false);
        state.value = MusicPlaybackState(
          trackId: track.trackId,
          isPlaying: false,
          isLoading: false,
        );
        try {
          await _player.pause();
        } catch (_) {}
        return;
      }
      _syncNotification(playing: true);
      state.value = MusicPlaybackState(
        trackId: track.trackId,
        isPlaying: true,
        isLoading: false,
      );
      try {
        await _player.resume();
        return;
      } catch (_) {
        await _startTrack(track);
        return;
      }
    }

    await _startTrack(track);
  }

  Future<void> _startTrack(MusicTrackRef track, {bool loop = false}) async {
    final seq = ++_playSeq;
    _durationMs = track.durationMs > 0 ? track.durationMs : 30000;
    progress.value = 0.0;
    state.value = MusicPlaybackState(
      trackId: track.trackId,
      isPlaying: false,
      isLoading: true,
    );

    try {
      await _player.stop();
      if (seq != _playSeq) return;
      await _player.setReleaseMode(loop ? ReleaseMode.loop : ReleaseMode.stop);
      final cachedPath =
          !kIsWeb ? await getCachedPreviewFilePath(track.trackId) : null;
      if (seq != _playSeq) return;
      if (cachedPath != null) {
        await _player.play(DeviceFileSource(cachedPath));
      } else {
        await _player.play(UrlSource(track.previewUrl));
        if (!kIsWeb) {
          unawaited(cachePreviewAudio(track.trackId, track.previewUrl));
        }
      }
      if (seq == _playSeq) {
        _syncNotification(playing: true);
        state.value = MusicPlaybackState(
          trackId: track.trackId,
          isPlaying: true,
          isLoading: false,
        );
      }
    } catch (_) {
      if (seq == _playSeq) {
        state.value = const MusicPlaybackState();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && this.state.value.isActive) {
      unawaited(stop());
    }
  }

  Future<void> stop() async {
    _playSeq++;
    progress.value = 0.0;
    try {
      await _player.stop();
    } catch (_) {}
    state.value = const MusicPlaybackState();
  }
}
