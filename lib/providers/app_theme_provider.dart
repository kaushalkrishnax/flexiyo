import 'package:flexiyo/core/theme/app_theme_preset.dart';
import 'package:flexiyo/services/app_icon_service.dart';
import 'package:flexiyo/services/local_notifications_service.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kAppThemePresetKey = 'flexiyo.app_theme_preset';

class AppThemePresetNotifier extends StateNotifier<AppThemePreset> {
  AppThemePresetNotifier()
      : super(AppThemePreset.byId(AppThemePreset.defaultId)) {
    _loadFromPrefs();
  }

  Future<void> _loadFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedId = prefs.getString(_kAppThemePresetKey);
      if (savedId != null && savedId.isNotEmpty) {
        final preset = AppThemePreset.byId(savedId);
        state = preset;
        LocalNotificationsService.instance
            .setActiveNotificationIcon(preset.notificationIcon);
        if (savedId != preset.id) {
          await prefs.setString(_kAppThemePresetKey, preset.id);
          await AppIconService.setLauncherAlias(preset.androidAlias);
        }
      }
    } catch (_) {}
  }

  Future<void> selectPreset(AppThemePreset preset) async {
    if (state.id == preset.id) return;
    state = preset;
    LocalNotificationsService.instance
        .setActiveNotificationIcon(preset.notificationIcon);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kAppThemePresetKey, preset.id);
    } catch (_) {}
    await AppIconService.setLauncherAlias(preset.androidAlias);
  }
}

final appThemePresetProvider =
    StateNotifierProvider<AppThemePresetNotifier, AppThemePreset>((ref) {
  return AppThemePresetNotifier();
});
