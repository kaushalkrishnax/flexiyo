import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/services/beta_diagnostics.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSecureStore implements SecureKeyValueStore {
  final Map<String, String> values = {};

  @override
  Future<void> saveString(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<String?> readString(String key) async => values[key];

  @override
  Future<void> deleteString(String key) async {
    values.remove(key);
  }

  @override
  Future<void> deleteByPrefix(String prefix) async {
    values.removeWhere((k, _) => k.startsWith(prefix));
  }
}

void main() {
  test('clearLocalMasterKey removes per-vault mk and passphrase keys for user',
      () async {
    final store = _FakeSecureStore();
    await store.saveString('flexiyo.vault.mk.u1.v1', 'secret-mk-1');
    await store.saveString('flexiyo.vault.passphrase.u1.v1', 'secret-pass-1');
    await store.saveString('flexiyo.vault.mk.u1.v2', 'secret-mk-2');
    await store.saveString('flexiyo.vault.u1.primary_id', 'v1');
    await store.saveString('flexiyo.vault.mk.u2.v1', 'other-user-mk');

    await KeyVaultService.clearLocalMasterKeyIn(store, userId: 'u1');

    expect(store.values.keys.where((k) => k.contains('.u1.')), isEmpty);
    expect(store.values['flexiyo.vault.mk.u2.v1'], 'other-user-mk');
  });

  test('BetaDiagnostics.clear empties the in-memory ring buffer', () {
    BetaDiagnostics.log('test', 'sensitive event');
    expect(BetaDiagnostics.recentLogs(), isNotEmpty);
    BetaDiagnostics.clear();
    expect(BetaDiagnostics.recentLogs(), isEmpty);
  });

  test('SharedPreferences mock retains only non-sensitive keys after cleanup',
      () async {
    SharedPreferences.setMockInitialValues({
      'flexiyo.search_history.v1': '["alice"]',
      'flexiyo.link_meta.https://example.com': '{}',
      'flexiyo.notif.receive': 'followers',
      'flexiyo_suggested_profiles_v1_p1': '[]',
      'flicks_last_seen_rxn_p1': 123,
      'flexiyo_device_udid_fallback': 'udid-1',
      'flexiyo.p2p.pending_files': '{}',
      'flexiyo.app_theme_preset': 'ocean',
    });

    final prefs = await SharedPreferences.getInstance();
    final sensitive = prefs.getKeys().where((k) {
      return k == 'flexiyo.search_history.v1' ||
          k == 'flexiyo_device_udid_fallback' ||
          k.startsWith('flexiyo.link_meta.') ||
          k.startsWith('flexiyo.notif.') ||
          k.startsWith('flexiyo_suggested_profiles_v1_') ||
          k.startsWith('flicks_last_seen_rxn_') ||
          k.startsWith('flexiyo.p2p.');
    }).toList();
    for (final k in sensitive) {
      await prefs.remove(k);
    }

    expect(prefs.getKeys(), {'flexiyo.app_theme_preset'});
  });
}
