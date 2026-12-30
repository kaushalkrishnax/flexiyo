import 'package:flexiyo/services/app_lock_service.dart';
import 'package:flutter_riverpod/legacy.dart';

class AppLockState {
  const AppLockState({
    this.initialized = false,
    this.mode = AppLockMode.none,
    this.isLocked = false,
    this.systemLockAvailable = false,
    this.failedAttempts = 0,
    this.lockoutUntilMs,
  });

  final bool initialized;
  final AppLockMode mode;
  final bool isLocked;
  final bool systemLockAvailable;
  final int failedAttempts;
  final int? lockoutUntilMs;

  bool get isEnabled => mode != AppLockMode.none;

  bool get isInCooldown =>
      lockoutUntilMs != null &&
      lockoutUntilMs! > DateTime.now().millisecondsSinceEpoch;

  AppLockState copyWith({
    bool? initialized,
    AppLockMode? mode,
    bool? isLocked,
    bool? systemLockAvailable,
    int? failedAttempts,
    int? lockoutUntilMs,
    bool clearLockout = false,
  }) {
    return AppLockState(
      initialized: initialized ?? this.initialized,
      mode: mode ?? this.mode,
      isLocked: isLocked ?? this.isLocked,
      systemLockAvailable: systemLockAvailable ?? this.systemLockAvailable,
      failedAttempts: failedAttempts ?? this.failedAttempts,
      lockoutUntilMs:
          clearLockout ? null : (lockoutUntilMs ?? this.lockoutUntilMs),
    );
  }
}

class AppLockNotifier extends StateNotifier<AppLockState> {
  AppLockNotifier() : super(const AppLockState()) {
    _initialize();
  }

  final AppLockService _service = AppLockService.instance;
  bool _authenticatingSystem = false;
  bool _wentToBackground = false;

  Future<void> _initialize() async {
    var mode = await _service.readMode();
    final systemAvailable = await _service.isSystemLockAvailable();
    final hasPin = await _service.hasPin();
    final failedAttempts = await _service.readFailedAttempts();
    final lockoutUntilMs = await _service.readLockoutUntilMs();

    if (mode == AppLockMode.pin && !hasPin) {
      mode = AppLockMode.none;
      await _service.saveMode(mode);
    }

    state = AppLockState(
      initialized: true,
      mode: mode,
      isLocked: mode != AppLockMode.none,
      systemLockAvailable: systemAvailable,
      failedAttempts: failedAttempts,
      lockoutUntilMs: lockoutUntilMs,
    );
  }

  Future<void> refreshSystemAvailability() async {
    final available = await _service.isSystemLockAvailable();
    state = state.copyWith(systemLockAvailable: available);
  }

  void onAppPaused() {
    if (_authenticatingSystem) return;
    if (state.isEnabled) {
      _wentToBackground = true;
    }
  }

  void onAppResumed() {
    if (_authenticatingSystem) return;
    if (_wentToBackground && state.isEnabled) {
      _wentToBackground = false;
      state = state.copyWith(isLocked: true);
    }
  }

  Future<bool> enableSystemLock() async {
    final available = await _service.isSystemLockAvailable();
    if (!available) {
      state = state.copyWith(systemLockAvailable: false);
      return false;
    }
    _authenticatingSystem = true;
    final ok = await _service.authenticateWithSystem(
      reason: 'Verify to enable System lock',
    );
    _authenticatingSystem = false;
    if (!ok) return false;
    await _service.saveMode(AppLockMode.system);
    await _service.clearPin();
    state = state.copyWith(
      mode: AppLockMode.system,
      isLocked: false,
      systemLockAvailable: true,
      failedAttempts: 0,
      clearLockout: true,
    );
    return true;
  }

  Future<void> enablePin(String pin) async {
    await _service.savePin(pin);
    await _service.saveMode(AppLockMode.pin);
    state = state.copyWith(
      mode: AppLockMode.pin,
      isLocked: false,
      failedAttempts: 0,
      clearLockout: true,
    );
  }

  Future<void> disable() async {
    await _service.saveMode(AppLockMode.none);
    await _service.clearPin();
    state = state.copyWith(
      mode: AppLockMode.none,
      isLocked: false,
      failedAttempts: 0,
      clearLockout: true,
    );
  }

  Future<bool> verifyPin(String pin) async {
    final lockout = await _service.readLockoutUntilMs();
    if (lockout != null) {
      state = state.copyWith(lockoutUntilMs: lockout);
      return false;
    }
    final ok = await _service.verifyPin(pin);
    if (ok) {
      await _service.resetFailedAttempts();
      state = state.copyWith(failedAttempts: 0, clearLockout: true);
      return true;
    }
    final result = await _service.recordFailedAttempt();
    state = state.copyWith(
      failedAttempts: result.attempts,
      lockoutUntilMs: result.lockoutUntilMs,
    );
    return false;
  }

  Future<bool> unlockWithPin(String pin) async {
    final ok = await verifyPin(pin);
    if (ok) {
      state = state.copyWith(isLocked: false);
    }
    return ok;
  }

  Future<bool> authenticateSystem({String reason = 'Unlock Flexiyo'}) async {
    _authenticatingSystem = true;
    final ok = await _service.authenticateWithSystem(reason: reason);
    _authenticatingSystem = false;
    return ok;
  }

  Future<bool> unlockWithSystem({String reason = 'Unlock'}) async {
    final ok = await authenticateSystem(reason: reason);
    if (ok) {
      state = state.copyWith(isLocked: false);
    }
    return ok;
  }

  void clearLockoutIfExpired() {
    if (state.lockoutUntilMs != null &&
        state.lockoutUntilMs! <= DateTime.now().millisecondsSinceEpoch) {
      state = state.copyWith(clearLockout: true);
    }
  }
}

final appLockProvider =
    StateNotifierProvider<AppLockNotifier, AppLockState>((ref) {
  return AppLockNotifier();
});
