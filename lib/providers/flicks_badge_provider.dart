import 'dart:async';
import 'dart:typed_data';

import 'package:flexiyo/models/flick.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FlicksBadgeState {
  const FlicksBadgeState({
    this.unviewedCount = 0,
    this.latestFlickId,
    this.latestPreviewBytes,
    this.hasUnseenReactions = false,
    this.latestReactionAt = 0,
  });

  final int unviewedCount;
  final String? latestFlickId;
  final Uint8List? latestPreviewBytes;
  final bool hasUnseenReactions;
  final int latestReactionAt;

  String get countLabel => unviewedCount >= 4 ? '4+' : '$unviewedCount';
}

final flicksBadgeProvider =
    StateNotifierProvider<FlicksBadgeNotifier, FlicksBadgeState>((ref) {
  return FlicksBadgeNotifier(ref);
});

class FlicksBadgeNotifier extends StateNotifier<FlicksBadgeState> {
  FlicksBadgeNotifier(this._ref) : super(const FlicksBadgeState());

  final dynamic _ref;
  bool _refreshing = false;

  String _seenKey(String profileId) => 'flicks_last_seen_rxn_$profileId';

  Future<void> hydrateFromInbox({
    required int unviewedCount,
    required int latestReactionAt,
    List<FlickItem> flicks = const [],
  }) async {
    final auth = _ref.read(authProvider);
    final profileId = auth.activeProfileId as String?;
    final userId = auth.user?.id as String?;
    if (profileId == null) return;
    final prefs = await SharedPreferences.getInstance();
    final lastSeen = prefs.getInt(_seenKey(profileId)) ?? 0;
    final hasUnseen = latestReactionAt > lastSeen;

    FlickItem? latest;
    for (final item in flicks) {
      if (latest == null || item.createdAt > latest.createdAt) {
        latest = item;
      }
    }

    Uint8List? previewBytes = state.latestPreviewBytes;
    String? latestFlickId = state.latestFlickId;
    if (latest != null) {
      latestFlickId = latest.id;
      if (latest.id != state.latestFlickId ||
          state.latestPreviewBytes == null) {
        previewBytes = await _loadPreviewBytes(latest, userId);
      }
    } else if (unviewedCount == 0) {
      latestFlickId = null;
      previewBytes = null;
    }

    if (!mounted) return;
    state = FlicksBadgeState(
      unviewedCount: unviewedCount,
      latestFlickId: latestFlickId,
      latestPreviewBytes: previewBytes,
      hasUnseenReactions: hasUnseen,
      latestReactionAt: latestReactionAt > state.latestReactionAt
          ? latestReactionAt
          : state.latestReactionAt,
    );
  }

  Future<Uint8List?> _loadPreviewBytes(FlickItem latest, String? userId) async {
    try {
      final api = _ref.read(apiServiceProvider) as ApiService;
      final rawBytes = await api.fetchFlickImageBytes(latest.flickUrl);
      if (latest.isEncrypted && userId != null) {
        final crypto = _ref.read(flickCryptoProvider);
        return await crypto.decryptMedia(
          userId: userId,
          item: latest,
          encryptedBytes: rawBytes,
        ) as Uint8List?;
      }
      return rawBytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> refresh() async {
    if (_refreshing) return;
    final auth = _ref.read(authProvider);
    final profileId = auth.activeProfileId as String?;
    final userId = auth.user?.id as String?;
    if (profileId == null || userId == null) return;

    _refreshing = true;
    try {
      final api = _ref.read(apiServiceProvider) as ApiService;
      final store = _ref.read(localChatKeyStoreProvider);
      final deviceId = await store.readDeviceId(userId) as int?;
      final results = await Future.wait([
        api.getFlicks(deviceId: deviceId),
        api.getMyFlicks(deviceId: deviceId),
      ]);
      final feed = results[0];
      final mine = results[1];

      FlickItem? latest;
      for (final item in feed) {
        if (latest == null || item.createdAt > latest.createdAt) {
          latest = item;
        }
      }

      Uint8List? previewBytes;
      if (latest != null) {
        if (latest.id == state.latestFlickId &&
            state.latestPreviewBytes != null) {
          previewBytes = state.latestPreviewBytes;
        } else {
          try {
            final rawBytes = await api.fetchFlickImageBytes(latest.flickUrl);
            if (latest.isEncrypted) {
              final crypto = _ref.read(flickCryptoProvider);
              previewBytes = await crypto.decryptMedia(
                userId: userId,
                item: latest,
                encryptedBytes: rawBytes,
              ) as Uint8List?;
            } else {
              previewBytes = rawBytes;
            }
          } catch (_) {
            previewBytes = null;
          }
        }
      }

      var maxReactedAt = 0;
      for (final item in mine) {
        for (final rxn in item.reactions) {
          if (rxn.reactedAt > maxReactedAt) {
            maxReactedAt = rxn.reactedAt;
          }
        }
      }

      final prefs = await SharedPreferences.getInstance();
      final lastSeen = prefs.getInt(_seenKey(profileId)) ?? 0;
      final hasUnseen = maxReactedAt > lastSeen;

      if (!mounted) return;
      state = FlicksBadgeState(
        unviewedCount: feed.length,
        latestFlickId: latest?.id,
        latestPreviewBytes: previewBytes,
        hasUnseenReactions: hasUnseen,
        latestReactionAt: maxReactedAt,
      );
    } catch (_) {
      // Keep prior badge state when network refresh fails.
    } finally {
      _refreshing = false;
    }
  }

  Future<void> markFlickViewed(
    String flickId, {
    int? remainingCount,
    FlickItem? nextFlick,
  }) async {
    final auth = _ref.read(authProvider);
    final userId = auth.user?.id as String?;
    final nextCount = remainingCount ??
        (state.unviewedCount > 0 ? state.unviewedCount - 1 : 0);
    if (nextCount <= 0) {
      state = FlicksBadgeState(
        unviewedCount: 0,
        latestFlickId: null,
        latestPreviewBytes: null,
        hasUnseenReactions: state.hasUnseenReactions,
        latestReactionAt: state.latestReactionAt,
      );
      return;
    }
    if (state.latestFlickId == flickId || state.latestPreviewBytes == null) {
      Uint8List? nextBytes;
      String? nextId = nextFlick?.id;
      if (nextFlick != null) {
        nextBytes = await _loadPreviewBytes(nextFlick, userId);
      }
      if (!mounted) return;
      state = FlicksBadgeState(
        unviewedCount: nextCount,
        latestFlickId: nextId,
        latestPreviewBytes: nextBytes,
        hasUnseenReactions: state.hasUnseenReactions,
        latestReactionAt: state.latestReactionAt,
      );
      return;
    }
    state = FlicksBadgeState(
      unviewedCount: nextCount,
      latestFlickId: state.latestFlickId,
      latestPreviewBytes: state.latestPreviewBytes,
      hasUnseenReactions: state.hasUnseenReactions,
      latestReactionAt: state.latestReactionAt,
    );
  }

  Future<void> markReactionsSeen() async {
    final profileId = _ref.read(authProvider).activeProfileId as String?;
    if (profileId == null) return;
    final seenAt = state.latestReactionAt > 0
        ? state.latestReactionAt
        : DateTime.now().millisecondsSinceEpoch ~/ 1000;
    state = FlicksBadgeState(
      unviewedCount: state.unviewedCount,
      latestFlickId: state.latestFlickId,
      latestPreviewBytes: state.latestPreviewBytes,
      hasUnseenReactions: false,
      latestReactionAt: seenAt,
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_seenKey(profileId), seenAt);
    } catch (_) {}
  }
}
