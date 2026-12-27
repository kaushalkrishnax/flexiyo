import 'dart:async';

import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

class FlexiyoAccountsState {
  const FlexiyoAccountsState({
    this.isLoading = true,
    this.isBusy = false,
    this.error,
    this.account = const {},
    this.profiles = const [],
    this.sessions = const [],
  });

  final bool isLoading;
  final bool isBusy;
  final String? error;
  final Map<String, dynamic> account;
  final List<Map<String, dynamic>> profiles;
  final List<Map<String, dynamic>> sessions;

  FlexiyoAccountsState copyWith({
    bool? isLoading,
    bool? isBusy,
    String? error,
    bool clearError = false,
    Map<String, dynamic>? account,
    List<Map<String, dynamic>>? profiles,
    List<Map<String, dynamic>>? sessions,
  }) {
    return FlexiyoAccountsState(
      isLoading: isLoading ?? this.isLoading,
      isBusy: isBusy ?? this.isBusy,
      error: clearError ? null : (error ?? this.error),
      account: account ?? this.account,
      profiles: profiles ?? this.profiles,
      sessions: sessions ?? this.sessions,
    );
  }
}

class FlexiyoAccountsNotifier extends StateNotifier<FlexiyoAccountsState> {
  FlexiyoAccountsNotifier(this._api, this._ref)
      : super(const FlexiyoAccountsState());

  final ApiService _api;
  final Ref _ref;

  Future<void> load() async {
    state = state.copyWith(
      isLoading: state.account.isEmpty,
      clearError: true,
    );
    try {
      final data = await _api.getAccountSummary();
      if (!mounted) return;
      final account = Map<String, dynamic>.from(data['account'] as Map? ?? {});
      final profiles = (data['profiles'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final sessions = (data['sessions'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      state = state.copyWith(
        isLoading: false,
        account: account,
        profiles: profiles,
        sessions: sessions,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  Future<T> _runBusy<T>(Future<T> Function() action) async {
    state = state.copyWith(isBusy: true);
    try {
      return await action();
    } finally {
      if (mounted) state = state.copyWith(isBusy: false);
    }
  }

  Future<void> saveDetails({
    required String accountName,
    required String dob,
    required String email,
  }) =>
      _runBusy(() async {
        await _api.updateAccountDetails(
          accountName: accountName,
          dob: dob,
          email: email,
        );
        await load();
      });

  Future<void> requestEmailOtp({required String target, String? email}) =>
      _runBusy(() => _api.requestAccountEmailVerification(
            target: target,
            email: email,
          ));

  Future<void> confirmEmailOtp({
    required String target,
    required String code,
  }) =>
      _runBusy(() async {
        await _api.confirmAccountEmailVerification(target: target, code: code);
        await load();
      });

  Future<void> saveRecoveryEmail(String email) => _runBusy(() async {
        await _api.updateRecoveryEmail(email);
        await load();
      });

  Future<Map<String, dynamic>> requestPasswordOtp() =>
      _runBusy(() => _api.requestPasswordChangeOtp());

  Future<void> changePassword({
    required String otp,
    required String newPassword,
  }) =>
      _runBusy(() async {
        await _api.changePasswordWithOtp(otp: otp, newPassword: newPassword);
        await load();
      });

  Future<void> revokeSession(int id) => _runBusy(() async {
        await _api.revokeAccountSession(id);
        await load();
      });

  Future<void> toggleReset(bool isScheduled) => _runBusy(() async {
        if (isScheduled) {
          await _api.cancelAccountReset();
        } else {
          await _api.scheduleAccountReset();
        }
        await load();
      });

  Future<void> toggleDeletion(bool isScheduled) => _runBusy(() async {
        if (isScheduled) {
          await _api.cancelAccountDeletion();
        } else {
          await _api.scheduleAccountDeletion();
        }
        await load();
      });

  Future<void> createProfile({
    required String username,
    String? name,
  }) =>
      _runBusy(() async {
        await _api.createMyProfile(username: username, name: name);
        await _ref.read(authProvider.notifier).refreshOwnProfiles();
        await load();
      });

  Future<void> transferProfile({
    required String profileId,
    required String targetEmail,
    required String password,
  }) =>
      _runBusy(() async {
        await _api.transferProfileOwnership(
          profileId,
          targetEmail: targetEmail,
          password: password,
        );
        await _ref.read(authProvider.notifier).refreshOwnProfiles();
        await load();
      });

  Future<void> runProfileAction(String profileId, String action) =>
      _runBusy(() async {
        if (action == 'switch') {
          await _ref.read(authProvider.notifier).switchProfile(profileId);
          return;
        }
        if (action == 'unmount') {
          final otherMounted = state.profiles.any(
            (p) =>
                p['id'] != profileId &&
                p['is_mounted'] == true &&
                p['deactivated_at'] == null,
          );
          final activeId = _ref.read(authProvider).activeProfile?.id;
          if (activeId == profileId && !otherMounted) {
            throw Exception(
              'Log in to another profile first before logging out of this one',
            );
          }
          await _api.unmountProfileFromDevice(profileId);
        } else if (action == 'mount') {
          await _api.mountProfileOnDevice(profileId);
        } else if (action == 'deactivate') {
          await _api.deactivateProfile(profileId);
          final activeId = _ref.read(authProvider).activeProfile?.id;
          final fallback =
              state.profiles.cast<Map<String, dynamic>?>().firstWhere(
                    (p) =>
                        p != null &&
                        p['id'] != profileId &&
                        p['is_mounted'] == true &&
                        p['deactivated_at'] == null,
                    orElse: () => null,
                  );
          if (activeId == profileId) {
            if (fallback != null) {
              await _ref
                  .read(authProvider.notifier)
                  .switchProfile(fallback['id'] as String);
              await load();
              await _ref.read(authProvider.notifier).refreshOwnProfiles();
            } else {
              await _ref.read(authProvider.notifier).logout();
            }
            return;
          }
        } else if (action == 'reactivate') {
          await _api.reactivateProfile(profileId);
        } else if (action == 'schedule_delete') {
          await _api.scheduleProfileDeletion(profileId);
        } else if (action == 'cancel_delete') {
          await _api.cancelProfileDeletion(profileId);
        }
        await load();
        await _ref.read(authProvider.notifier).refreshOwnProfiles();

        final activeId = _ref.read(authProvider).activeProfile?.id;
        if ((action == 'unmount' || action == 'deactivate') &&
            activeId == profileId) {
          final fallback =
              state.profiles.cast<Map<String, dynamic>?>().firstWhere(
                    (p) =>
                        p != null &&
                        p['id'] != profileId &&
                        p['is_mounted'] == true &&
                        p['deactivated_at'] == null,
                    orElse: () => null,
                  );
          if (fallback != null) {
            await _ref
                .read(authProvider.notifier)
                .switchProfile(fallback['id'] as String);
          }
        }
      });
}

final accountsProvider = StateNotifierProvider.autoDispose<
    FlexiyoAccountsNotifier, FlexiyoAccountsState>((ref) {
  final api = ref.watch(apiServiceProvider);
  return FlexiyoAccountsNotifier(api, ref);
});
