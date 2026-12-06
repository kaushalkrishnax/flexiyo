import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum NotificationAudience {
  everyone('everyone', 'From everyone'),
  followers('followers', 'From followers'),
  disabled('disabled', 'Disabled');

  const NotificationAudience(this.apiValue, this.label);
  final String apiValue;
  final String label;

  static NotificationAudience fromString(String? raw) {
    return NotificationAudience.values.firstWhere(
      (e) => e.apiValue == raw,
      orElse: () => NotificationAudience.everyone,
    );
  }
}

class NotificationSettings {
  const NotificationSettings({
    this.receiveMode = NotificationAudience.everyone,
    this.showContentMode = NotificationAudience.everyone,
  });

  final NotificationAudience receiveMode;
  final NotificationAudience showContentMode;

  NotificationSettings copyWith({
    NotificationAudience? receiveMode,
    NotificationAudience? showContentMode,
  }) {
    return NotificationSettings(
      receiveMode: receiveMode ?? this.receiveMode,
      showContentMode: showContentMode ?? this.showContentMode,
    );
  }
}

class NotificationSettingsNotifier extends StateNotifier<NotificationSettings> {
  NotificationSettingsNotifier() : super(const NotificationSettings()) {
    unawaited(_load());
  }

  static const _receiveKey = 'flexiyo.notif.receive';
  static const _contentKey = 'flexiyo.notif.show_content';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final receive =
          NotificationAudience.fromString(prefs.getString(_receiveKey));
      final content =
          NotificationAudience.fromString(prefs.getString(_contentKey));
      if (mounted) {
        state = NotificationSettings(
          receiveMode: receive,
          showContentMode: content,
        );
      }
    } catch (_) {}

    try {
      final token = await SecureKeys.instance.getJwt();
      if (token == null || token.isEmpty) return;
      final resp = await Dio().get<Map<String, dynamic>>(
        '${AppConstants.apiBaseUrl}/api/users/me/notifications',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final data = resp.data;
      if (data == null || !mounted) return;
      final remote = NotificationSettings(
        receiveMode: NotificationAudience.fromString(
          data['receiveMode'] as String?,
        ),
        showContentMode: NotificationAudience.fromString(
          data['showContentMode'] as String?,
        ),
      );
      state = remote;
      await _persistLocal(remote);
    } catch (_) {}
  }

  Future<void> _persistLocal(NotificationSettings next) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_receiveKey, next.receiveMode.apiValue);
      await prefs.setString(_contentKey, next.showContentMode.apiValue);
    } catch (_) {}
  }

  Future<void> _syncRemote(NotificationSettings next) async {
    try {
      final token = await SecureKeys.instance.getJwt();
      if (token == null || token.isEmpty) return;
      await Dio().patch<void>(
        '${AppConstants.apiBaseUrl}/api/users/me/notifications',
        data: {
          'receiveMode': next.receiveMode.apiValue,
          'showContentMode': next.showContentMode.apiValue,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
    } catch (_) {}
  }

  Future<void> setReceiveMode(NotificationAudience mode) async {
    final next = state.copyWith(receiveMode: mode);
    state = next;
    await _persistLocal(next);
    unawaited(_syncRemote(next));
  }

  Future<void> setShowContentMode(NotificationAudience mode) async {
    if (state.receiveMode == NotificationAudience.disabled) return;
    final next = state.copyWith(showContentMode: mode);
    state = next;
    await _persistLocal(next);
    unawaited(_syncRemote(next));
  }
}

final notificationSettingsProvider =
    StateNotifierProvider<NotificationSettingsNotifier, NotificationSettings>(
  (ref) => NotificationSettingsNotifier(),
);
