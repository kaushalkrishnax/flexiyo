import 'dart:async';

import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/features/key_vault/bip39_service.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/models/user.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/device_fingerprint_service.dart';
import 'package:flexiyo/services/push_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

class AuthState {
  const AuthState({
    this.token,
    this.user,
    this.activeProfileId,
    this.ownProfiles = const [],
    this.isLoading = false,
    this.isInitialized = false,
    this.isOnboarding = false,
    this.requiresVaultUnlock = false,
    this.isServerRecoveryEnabled = true,
    this.primaryVaultId,
  });

  final String? token;
  final User? user;
  final String? activeProfileId;
  final List<UserProfile> ownProfiles;
  final bool isLoading;
  final bool isInitialized;
  final bool isOnboarding;
  final bool requiresVaultUnlock;
  final bool isServerRecoveryEnabled;
  final String? primaryVaultId;

  bool get isAuthenticated => token != null && token!.isNotEmpty;

  UserProfile? get activeProfile {
    if (ownProfiles.isEmpty) return null;
    if (activeProfileId != null) {
      for (final p in ownProfiles) {
        if (p.id == activeProfileId) return p;
      }
    }
    return ownProfiles.first;
  }

  AuthState copyWith({
    String? token,
    User? user,
    String? activeProfileId,
    List<UserProfile>? ownProfiles,
    bool? isLoading,
    bool? isInitialized,
    bool? isOnboarding,
    bool? requiresVaultUnlock,
    bool? isServerRecoveryEnabled,
    String? primaryVaultId,
  }) {
    return AuthState(
      token: token ?? this.token,
      user: user ?? this.user,
      activeProfileId: activeProfileId ?? this.activeProfileId,
      ownProfiles: ownProfiles ?? this.ownProfiles,
      isLoading: isLoading ?? this.isLoading,
      isInitialized: isInitialized ?? this.isInitialized,
      isOnboarding: isOnboarding ?? this.isOnboarding,
      requiresVaultUnlock: requiresVaultUnlock ?? this.requiresVaultUnlock,
      isServerRecoveryEnabled:
          isServerRecoveryEnabled ?? this.isServerRecoveryEnabled,
      primaryVaultId: primaryVaultId ?? this.primaryVaultId,
    );
  }
}

class AuthController extends StateNotifier<AuthState> {
  AuthController(this._secureKeys, [this._ref]) : super(const AuthState());

  final SecureKeys _secureKeys;
  final Ref? _ref;

  Future<void> bootstrap() async {
    final token = await _secureKeys.getJwt();
    if (token == null || token.isEmpty) {
      state = const AuthState(isInitialized: true);
      return;
    }

    state = state.copyWith(token: token, isLoading: true);
    try {
      final service =
          ApiService(_secureKeys, onServerRejected: invalidateSession);
      final me = await service.getMe();
      final savedProfileId = await _secureKeys.getActiveProfileId();
      final vaultService = KeyVaultService(_secureKeys);
      final localPrimaryId = await vaultService.readPrimaryVaultId(me.id);
      final serverPrimaryId = me.primaryVaultId;
      final existingMk = await vaultService.readMasterKey(
        userId: me.id,
        vaultId: serverPrimaryId,
      );
      final mismatch = serverPrimaryId != null &&
          serverPrimaryId.isNotEmpty &&
          localPrimaryId != serverPrimaryId;
      final needsUnlock = me.hasKeyVault == true && (existingMk == null || mismatch);
      state = state.copyWith(
        token: token,
        user: me,
        activeProfileId: savedProfileId,
        isLoading: false,
        isInitialized: true,
        requiresVaultUnlock: needsUnlock,
        primaryVaultId: serverPrimaryId ?? localPrimaryId,
        isServerRecoveryEnabled: me.isServerRecoveryEnabled ?? false,
      );
      unawaited(_syncOwnProfiles(preferredProfileId: savedProfileId));
      unawaited(_registerForPush());
      if (me.hasKeyVault != true) {
        unawaited(_ensureVaultInBackground(userId: me.id));
      }
    } on UnauthorizedException {
      await invalidateSession();
    } catch (_) {
      state = state.copyWith(isLoading: false, isInitialized: true);
    }
  }

  Future<bool> login(
      {required String username, required String password}) async {
    state = state.copyWith(isLoading: true);
    try {
      final service =
          ApiService(_secureKeys, onServerRejected: invalidateSession);
      final deviceHash =
          await DeviceFingerprintService.getDeviceRateLimitHash();
      final result = await service.login(
        username: username,
        password: password,
        sessionDeviceHash: deviceHash,
      );
      final token = result['token'] as String?;
      final profileId = result['profile_id'] as String?;
      final userMap = (result['user'] as Map<String, dynamic>?) ?? const {};
      if (token == null || token.isEmpty) {
        throw Exception('Authentication failed.');
      }

      final user = userMap.containsKey('id')
          ? User.fromJson(userMap)
          : const User(id: 'local-user');

      await _secureKeys.saveJwt(token);
      if (profileId != null && profileId.isNotEmpty) {
        await _secureKeys.saveActiveProfileId(profileId);
      }
      final hasKeyVault = result['hasKeyVault'] == true;
      final hasPassword = result['hasPassword'] is bool
          ? result['hasPassword'] as bool
          : password.isNotEmpty;
      final serverRecovery =
          (result['serverRecoveryEnabled'] ?? result['isServerRecoveryEnabled']) == true;
      final serverPrimaryId = result['primary_vault_id'] as String?;
      final vaultService = KeyVaultService(_secureKeys);
      final localPrimaryId = await vaultService.readPrimaryVaultId(user.id);
      final existingMk = await vaultService.readMasterKey(
        userId: user.id,
        vaultId: serverPrimaryId,
      );
      final needsUnlock = hasKeyVault &&
          (existingMk == null ||
              (serverPrimaryId != null && localPrimaryId != serverPrimaryId));

      state = state.copyWith(
        token: token,
        user: user.copyWith(
          primaryVaultId: serverPrimaryId,
          hasKeyVault: hasKeyVault,
          hasPassword: hasPassword,
          isServerRecoveryEnabled: serverRecovery,
        ),
        activeProfileId: profileId,
        isLoading: false,
        isInitialized: true,
        requiresVaultUnlock: needsUnlock,
        primaryVaultId: serverPrimaryId,
        isServerRecoveryEnabled: serverRecovery,
      );
      unawaited(_syncOwnProfiles(preferredProfileId: profileId));
      unawaited(_registerForPush());
      if (!hasKeyVault) {
        unawaited(_ensureVaultInBackground(
          userId: user.id,
          password: hasPassword ? password : null,
        ));
      }
      return needsUnlock;
    } catch (error) {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  Future<void> register({
    required String username,
    required String password,
    String? email,
  }) async {
    state = state.copyWith(isLoading: true);
    try {
      final service =
          ApiService(_secureKeys, onServerRejected: invalidateSession);
      final deviceHash =
          await DeviceFingerprintService.getDeviceRateLimitHash();
      final result = await service.register(
        username: username,
        password: password,
        email: email,
        sessionDeviceHash: deviceHash,
      );
      final token = result['token'] as String?;
      final profileId = result['profile_id'] as String?;
      final userMap = (result['user'] as Map<String, dynamic>?) ?? const {};
      if (token == null || token.isEmpty) {
        throw Exception('Registration failed.');
      }

      final user = userMap.containsKey('id')
          ? User.fromJson(userMap)
          : User(id: 'local-user', email: email);

      await _secureKeys.saveJwt(token);
      if (profileId != null && profileId.isNotEmpty) {
        await _secureKeys.saveActiveProfileId(profileId);
      }
      final hasKeyVault = result['hasKeyVault'] == true;
      final hasPassword = result['hasPassword'] is bool
          ? result['hasPassword'] as bool
          : password.isNotEmpty;
      final serverRecovery =
          (result['serverRecoveryEnabled'] ?? result['isServerRecoveryEnabled']) == true;
      state = state.copyWith(
        token: token,
        user: user.copyWith(
          hasKeyVault: hasKeyVault,
          hasPassword: hasPassword,
          isServerRecoveryEnabled: serverRecovery,
        ),
        activeProfileId: profileId,
        isLoading: false,
        isInitialized: true,
        isOnboarding: true,
        requiresVaultUnlock: hasKeyVault,
        isServerRecoveryEnabled: serverRecovery,
      );
      unawaited(_syncOwnProfiles(preferredProfileId: profileId));
      unawaited(_registerForPush());
      if (!hasKeyVault) {
        unawaited(_ensureVaultInBackground(
          userId: user.id,
          password: hasPassword ? password : null,
        ));
      }
    } catch (error) {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  Future<void> _ensureVaultInBackground({
    required String userId,
    String? password,
  }) async {
    if (userId.isEmpty || userId == 'local-user' || userId == 'google-user') {
      return;
    }
    try {
      final vaultService = KeyVaultService(_secureKeys);
      final existing = await vaultService.getVault();
      if (existing != null) return;

      final mk = KeyVaultCrypto.generateMasterKey();
      try {
        final bip39 = await Bip39Service.loadFromAsset();
        final mnemonic = bip39.generateMnemonic();
        final blob = await KeyVaultCrypto.wrapMasterKey(
          userId: userId,
          masterKey: mk,
          mnemonic: mnemonic,
        );
        final vault = await vaultService.initializeVault(blob: blob);
        final version = (vault['version'] as num?)?.toInt() ?? 1;
        final vaultId = vault['vaultId'] as String?;
        await vaultService.storeMasterKey(mk, userId: userId, vaultId: vaultId);
        await vaultService.storePassphraseCache(
          userId: userId,
          mnemonic: mnemonic,
          vaultVersion: version,
          vaultId: vaultId,
        );
        var recoveryEnabled = false;
        if (password != null && password.isNotEmpty) {
          final prepared = await vaultService.prepareRecovery(isFreshInit: true);
          final pepper = KeyVaultCrypto.decodeBase64Url(
            prepared['perUserPepper'] as String,
          );
          try {
            final recoveryBlob = await KeyVaultCrypto.wrapMasterKeyForRecovery(
              userId: userId,
              masterKey: mk,
              password: password,
              perUserPepper: pepper,
            );
            await vaultService.commitRecovery(
              pepperTicket: prepared['pepperTicket'] as String,
              recoveryBlob: recoveryBlob,
              isFreshInit: true,
            );
            recoveryEnabled = true;
          } finally {
            KeyVaultCrypto.zeroBytes(pepper);
          }
        }
        if (state.user?.id == userId) {
          state = state.copyWith(
            user: state.user?.copyWith(
              hasKeyVault: true,
              primaryVaultId: vaultId,
              isServerRecoveryEnabled: recoveryEnabled,
            ),
            primaryVaultId: vaultId,
            requiresVaultUnlock: false,
            isServerRecoveryEnabled: recoveryEnabled,
          );
        }
      } finally {
        KeyVaultCrypto.zeroBytes(mk);
      }
    } catch (_) {}
  }

  Future<void> _initializeVaultAfterSignup({
    required String userId,
    required String password,
  }) async {
    final mk = KeyVaultCrypto.generateMasterKey();
    try {
      final vaultService = KeyVaultService(_secureKeys);
      final bip39 = await Bip39Service.loadFromAsset();
      final mnemonic = bip39.generateMnemonic();
      final blob = await KeyVaultCrypto.wrapMasterKey(
        userId: userId,
        masterKey: mk,
        mnemonic: mnemonic,
      );
      final vault = await vaultService.initializeVault(blob: blob);
      final version = (vault['version'] as num?)?.toInt() ?? 1;
      final vaultId = vault['vaultId'] as String?;
      await vaultService.storeMasterKey(mk, userId: userId, vaultId: vaultId);
      await vaultService.storePassphraseCache(
        userId: userId,
        mnemonic: mnemonic,
        vaultVersion: version,
        vaultId: vaultId,
      );
      var recoveryEnabled = false;
      if (password.isNotEmpty) {
        final prepared = await vaultService.prepareRecovery(isFreshInit: true);
        final pepper = KeyVaultCrypto.decodeBase64Url(
          prepared['perUserPepper'] as String,
        );
        try {
          final recoveryBlob = await KeyVaultCrypto.wrapMasterKeyForRecovery(
            userId: userId,
            masterKey: mk,
            password: password,
            perUserPepper: pepper,
          );
          await vaultService.commitRecovery(
            pepperTicket: prepared['pepperTicket'] as String,
            recoveryBlob: recoveryBlob,
            isFreshInit: true,
          );
          recoveryEnabled = true;
        } finally {
          KeyVaultCrypto.zeroBytes(pepper);
        }
      }
      if (state.user?.id == userId) {
        state = state.copyWith(
          user: state.user?.copyWith(
            hasKeyVault: true,
            primaryVaultId: vaultId,
            isServerRecoveryEnabled: recoveryEnabled,
          ),
          primaryVaultId: vaultId,
          requiresVaultUnlock: false,
          isServerRecoveryEnabled: recoveryEnabled,
        );
      }
    } catch (_) {
    } finally {
      KeyVaultCrypto.zeroBytes(mk);
    }
  }

  Future<bool> loginWithGoogle({
    required String idToken,
  }) async {
    state = state.copyWith(isLoading: true);
    try {
      final service =
          ApiService(_secureKeys, onServerRejected: invalidateSession);
      final deviceHash =
          await DeviceFingerprintService.getDeviceRateLimitHash();
      final result = await service.loginWithGoogle(
        idToken: idToken,
        sessionDeviceHash: deviceHash,
      );
      final token = result['token'] as String?;
      final profileId = result['profile_id'] as String?;
      final userMap = (result['user'] as Map<String, dynamic>?) ?? const {};
      if (token == null || token.isEmpty) {
        throw Exception('Google authentication failed.');
      }

      final user = userMap.containsKey('id')
          ? User.fromJson(userMap)
          : const User(id: 'google-user');

      await _secureKeys.saveJwt(token);
      if (profileId != null && profileId.isNotEmpty) {
        await _secureKeys.saveActiveProfileId(profileId);
      }
      final hasKeyVault = result['hasKeyVault'] == true;
      final hasPassword = result['hasPassword'] is bool
          ? result['hasPassword'] as bool
          : false;
      final serverRecovery =
          (result['serverRecoveryEnabled'] ?? result['isServerRecoveryEnabled']) == true;
      final serverPrimaryId = result['primary_vault_id'] as String?;
      final vaultService = KeyVaultService(_secureKeys);
      final localPrimaryId = await vaultService.readPrimaryVaultId(user.id);
      final existingMk = await vaultService.readMasterKey(
        userId: user.id,
        vaultId: serverPrimaryId,
      );
      final needsUnlock = hasKeyVault &&
          (existingMk == null ||
              (serverPrimaryId != null && localPrimaryId != serverPrimaryId));

      state = state.copyWith(
        token: token,
        user: user.copyWith(
          primaryVaultId: serverPrimaryId,
          hasKeyVault: hasKeyVault,
          hasPassword: hasPassword,
          isServerRecoveryEnabled: serverRecovery,
        ),
        activeProfileId: profileId,
        isLoading: false,
        isInitialized: true,
        requiresVaultUnlock: needsUnlock,
        primaryVaultId: serverPrimaryId,
        isServerRecoveryEnabled: serverRecovery,
      );
      unawaited(_syncOwnProfiles(preferredProfileId: profileId));
      unawaited(_registerForPush());
      if (!hasKeyVault) {
        unawaited(_ensureVaultInBackground(userId: user.id));
      }
      return needsUnlock;
    } catch (error) {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  Future<void> updateEmail(String email) async {
    final service = ApiService(_secureKeys);
    await service.addOrUpdateEmail(email);
    if (state.user != null) {
      state = state.copyWith(
        user: state.user!.copyWith(email: email, emailVerified: false),
      );
    }
  }

  Future<void> verifyEmail(String code) async {
    final service = ApiService(_secureKeys);
    await service.verifyEmail(code);
    if (state.user != null) {
      state = state.copyWith(
        user: state.user!.copyWith(emailVerified: true),
      );
    }
  }

  void completeOnboarding() {
    state = state.copyWith(isOnboarding: false);
  }

  void clearVaultUnlockRequired({String? primaryVaultId}) {
    state = state.copyWith(
      requiresVaultUnlock: false,
      primaryVaultId: primaryVaultId ?? state.primaryVaultId,
    );
  }

  Future<void> syncPrimaryVaultIdFromServer(String? serverPrimaryVaultId) async {
    final userId = state.user?.id;
    if (userId == null ||
        userId.isEmpty ||
        serverPrimaryVaultId == null ||
        serverPrimaryVaultId.isEmpty) {
      return;
    }
    final localPrimaryId =
        await KeyVaultService(_secureKeys).readPrimaryVaultId(userId);
    if (localPrimaryId != serverPrimaryVaultId) {
      state = state.copyWith(
        requiresVaultUnlock: true,
        primaryVaultId: serverPrimaryVaultId,
      );
    }
  }

  Future<void> completePairedLogin({
    required String token,
    required User user,
  }) async {
    await _secureKeys.saveJwt(token);
    state = state.copyWith(
      token: token,
      user: user,
      isLoading: false,
      isInitialized: true,
      isOnboarding: false,
    );
    unawaited(_syncOwnProfiles());
    unawaited(_registerForPush());
  }

  Future<void>? _syncOwnProfilesInFlight;

  Future<void> _syncOwnProfiles({
    String? preferredProfileId,
    bool rethrowErrors = false,
  }) async {
    final existing = _syncOwnProfilesInFlight;
    if (existing != null) {
      await existing;
      return;
    }
    final future = () async {
      try {
        final service =
            ApiService(_secureKeys, onServerRejected: invalidateSession);
        final profiles = await service.getMyProfiles();
        if (profiles.isEmpty) return;
        await LocalDb.instance
            .upsertUserProfiles(profiles.map((p) => p.toDbRow()).toList());

        final resolvedId = preferredProfileId != null &&
                profiles.any((p) => p.id == preferredProfileId)
            ? preferredProfileId
            : (state.activeProfileId != null &&
                    profiles.any((p) => p.id == state.activeProfileId)
                ? state.activeProfileId!
                : profiles.first.id);

        await _secureKeys.saveActiveProfileId(resolvedId);
        state = state.copyWith(
          ownProfiles: profiles,
          activeProfileId: resolvedId,
        );
      } catch (_) {
        if (rethrowErrors) rethrow;
      }
    }();
    _syncOwnProfilesInFlight = future;
    try {
      await future;
    } finally {
      _syncOwnProfilesInFlight = null;
    }
  }

  Future<void> refreshOwnProfiles({bool rethrowErrors = false}) =>
      _syncOwnProfiles(
        preferredProfileId: state.activeProfileId,
        rethrowErrors: rethrowErrors,
      );

  Future<void> switchProfile(String profileId) async {
    await _secureKeys.saveActiveProfileId(profileId);
    state = state.copyWith(activeProfileId: profileId);
  }

  void updateCachedProfile(UserProfile updated) {
    final next = [
      for (final p in state.ownProfiles)
        if (p.id == updated.id) updated else p,
    ];
    if (!next.any((p) => p.id == updated.id)) {
      next.add(updated);
    }
    state = state.copyWith(ownProfiles: next);
    unawaited(LocalDb.instance.upsertUserProfile(updated.toDbRow()));
  }

  Future<void> logout() async {
    // Stop this device from receiving push for the account first
    try {
      await _unregisterFromPush();
      await ApiService(_secureKeys).logout();
    } catch (_) {}
    await invalidateSession();
  }

  Future<void> invalidateSession() async {
    final previousUserId = state.user?.id;
    await _secureKeys.clearJwt();
    await _secureKeys.clearActiveProfileId();
    await KeyVaultService(_secureKeys).clearLocalMasterKey(userId: previousUserId);
    await _ref?.read(chatsProvider.notifier).reset();
    await LocalDb.instance.clearAllUserData();
    state = const AuthState(isInitialized: true);
  }

  // Registers this device for background push notifications.
  Future<void> _registerForPush() async {
    await PushService.init(
      register: (token, platform) async {
        final service =
            ApiService(_secureKeys, onServerRejected: invalidateSession);
        await service.registerPushToken(token, platform: platform);
      },
      getVapidPublicKey: () => ApiService(_secureKeys).getVapidPublicKey(),
    );
  }

  Future<void> _unregisterFromPush() async {
    await PushService.unregister(
      unregister: (token) async {
        await ApiService(_secureKeys).unregisterPushToken(token);
      },
    );
  }
}

final authProvider = StateNotifierProvider<AuthController, AuthState>((ref) {
  final secureKeys = ref.watch(secureKeysProvider);
  final controller = AuthController(secureKeys, ref);
  controller.bootstrap();
  return controller;
});
