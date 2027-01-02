import 'package:flexiyo/features/backup/backup_models.dart';
import 'package:flexiyo/features/backup/backup_service.dart';
import 'package:flexiyo/features/backup/google_drive_backup_client.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

class BackupState {
  const BackupState({
    this.initialized = false,
    this.connectedAccount,
    this.frequency = BackupFrequency.manual,
    this.lastBackupAtMs,
    this.lastBackupBytes = 0,
    this.lastBackupStatus,
    this.remoteBackup,
    this.isConnecting = false,
    this.isBackingUp = false,
    this.isRestoring = false,
    this.isCheckingRemote = false,
    this.progress = 0,
    this.statusText,
    this.errorMessage,
    this.lastRestoreResult,
  });

  final bool initialized;
  final DriveBackupAccount? connectedAccount;
  final BackupFrequency frequency;
  final int? lastBackupAtMs;
  final int lastBackupBytes;
  final String? lastBackupStatus;
  final RemoteBackupSummary? remoteBackup;
  final bool isConnecting;
  final bool isBackingUp;
  final bool isRestoring;
  final bool isCheckingRemote;
  final double progress;
  final String? statusText;
  final String? errorMessage;
  final RestoreRunResult? lastRestoreResult;

  bool get isBusy => isConnecting || isBackingUp || isRestoring;
  bool get isConnected => connectedAccount != null;

  BackupState copyWith({
    bool? initialized,
    DriveBackupAccount? connectedAccount,
    bool clearAccount = false,
    BackupFrequency? frequency,
    int? lastBackupAtMs,
    int? lastBackupBytes,
    String? lastBackupStatus,
    RemoteBackupSummary? remoteBackup,
    bool clearRemoteBackup = false,
    bool? isConnecting,
    bool? isBackingUp,
    bool? isRestoring,
    bool? isCheckingRemote,
    double? progress,
    String? statusText,
    bool clearStatusText = false,
    String? errorMessage,
    bool clearError = false,
    RestoreRunResult? lastRestoreResult,
    bool clearRestoreResult = false,
  }) {
    return BackupState(
      initialized: initialized ?? this.initialized,
      connectedAccount:
          clearAccount ? null : (connectedAccount ?? this.connectedAccount),
      frequency: frequency ?? this.frequency,
      lastBackupAtMs: lastBackupAtMs ?? this.lastBackupAtMs,
      lastBackupBytes: lastBackupBytes ?? this.lastBackupBytes,
      lastBackupStatus: lastBackupStatus ?? this.lastBackupStatus,
      remoteBackup:
          clearRemoteBackup ? null : (remoteBackup ?? this.remoteBackup),
      isConnecting: isConnecting ?? this.isConnecting,
      isBackingUp: isBackingUp ?? this.isBackingUp,
      isRestoring: isRestoring ?? this.isRestoring,
      isCheckingRemote: isCheckingRemote ?? this.isCheckingRemote,
      progress: progress ?? this.progress,
      statusText: clearStatusText ? null : (statusText ?? this.statusText),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      lastRestoreResult: clearRestoreResult
          ? null
          : (lastRestoreResult ?? this.lastRestoreResult),
    );
  }
}

class BackupController extends StateNotifier<BackupState> {
  BackupController(this._ref) : super(const BackupState());

  final Ref _ref;

  BackupService get _service => BackupService(
        secureKeys: _ref.read(secureKeysProvider),
      );

  String? get _userId => _ref.read(authProvider).user?.id;

  Future<void> load() async {
    final account = await GoogleDriveBackupClient.instance.loadSavedAccount();
    final frequency = await _service.getFrequency();
    final stats = await _service.loadLocalStats();
    state = state.copyWith(
      initialized: true,
      connectedAccount: account,
      clearAccount: account == null,
      frequency: frequency,
      lastBackupAtMs: stats.lastAtMs,
      lastBackupBytes: stats.lastBytes,
      lastBackupStatus: stats.lastStatus,
      clearError: true,
    );
    if (account != null) {
      await checkRemoteBackup(interactive: false);
    }
  }

  Future<void> connectDrive() async {
    state = state.copyWith(isConnecting: true, clearError: true);
    try {
      final account =
          await GoogleDriveBackupClient.instance.connect(interactive: true);
      state = state.copyWith(
        isConnecting: false,
        connectedAccount: account,
        clearAccount: account == null,
      );
      if (account != null) {
        await checkRemoteBackup(interactive: false);
      }
    } catch (e) {
      state = state.copyWith(
        isConnecting: false,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> disconnectDrive() async {
    state = state.copyWith(isConnecting: true, clearError: true);
    try {
      await GoogleDriveBackupClient.instance.disconnect();
      state = state.copyWith(
        isConnecting: false,
        clearAccount: true,
        clearRemoteBackup: true,
        clearRestoreResult: true,
        clearStatusText: true,
      );
    } catch (e) {
      state = state.copyWith(
        isConnecting: false,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> setFrequency(BackupFrequency frequency) async {
    await _service.setFrequency(frequency);
    state = state.copyWith(frequency: frequency);
  }

  Future<void> checkRemoteBackup({bool interactive = false}) async {
    final userId = _userId;
    if (userId == null || !state.isConnected) return;
    state = state.copyWith(isCheckingRemote: true, clearError: true);
    try {
      final summary = await _service.inspectRemoteBackup(
        userId: userId,
        interactive: interactive,
      );
      state = state.copyWith(
        isCheckingRemote: false,
        remoteBackup: summary,
        clearRemoteBackup: summary == null,
      );
    } catch (e) {
      state = state.copyWith(
        isCheckingRemote: false,
        errorMessage: e.toString(),
      );
    }
  }

  Future<BackupRunResult?> backUpNow({
    bool replaceIncompatibleVault = false,
  }) async {
    final userId = _userId;
    if (userId == null) return null;
    state = state.copyWith(
      isBackingUp: true,
      progress: 0,
      statusText: 'Starting backup...',
      clearError: true,
    );
    try {
      final result = await _service.runBackup(
        userId: userId,
        interactive: true,
        replaceIncompatibleVault: replaceIncompatibleVault,
        onProgress: (progress, status) {
          if (mounted) {
            state = state.copyWith(progress: progress, statusText: status);
          }
        },
      );
      final stats = await _service.loadLocalStats();
      state = state.copyWith(
        isBackingUp: false,
        progress: 1,
        statusText: null,
        clearStatusText: true,
        lastBackupAtMs: stats.lastAtMs,
        lastBackupBytes: stats.lastBytes,
        lastBackupStatus: stats.lastStatus,
      );
      await checkRemoteBackup(interactive: false);
      return result;
    } catch (e) {
      state = state.copyWith(
        isBackingUp: false,
        clearStatusText: true,
        errorMessage: e.toString(),
      );
      return null;
    }
  }

  Future<RestoreRunResult?> restoreNow() async {
    final userId = _userId;
    if (userId == null) return null;
    state = state.copyWith(
      isRestoring: true,
      progress: 0,
      statusText: 'Starting restore...',
      clearError: true,
      clearRestoreResult: true,
    );
    try {
      final result = await _service.runRestore(
        userId: userId,
        interactive: true,
        onProgress: (progress, status) {
          if (mounted) {
            state = state.copyWith(progress: progress, statusText: status);
          }
        },
      );
      state = state.copyWith(
        isRestoring: false,
        progress: result.isSuccess ? 1 : 0,
        clearStatusText: true,
        lastRestoreResult: result,
        errorMessage: result.isSuccess ? null : result.errorMessage,
      );
      return result;
    } catch (e) {
      state = state.copyWith(
        isRestoring: false,
        clearStatusText: true,
        errorMessage: e.toString(),
      );
      return null;
    }
  }

  // Runs silently on launch/resume when auto-backup is enabled and overdue.
  Future<void> maybeRunScheduledBackup() async {
    final userId = _userId;
    if (userId == null || state.isBusy) return;
    if (!state.initialized) {
      await load();
    }
    if (!state.isConnected) return;
    final interval = state.frequency.interval;
    if (interval == null) return;
    final lastMs = state.lastBackupAtMs ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - lastMs < interval.inMilliseconds) return;

    try {
      await _service.runBackup(userId: userId, interactive: false);
      final stats = await _service.loadLocalStats();
      state = state.copyWith(
        lastBackupAtMs: stats.lastAtMs,
        lastBackupBytes: stats.lastBytes,
        lastBackupStatus: stats.lastStatus,
      );
    } catch (_) {}
  }
}

final backupProvider =
    StateNotifierProvider<BackupController, BackupState>((ref) {
  return BackupController(ref);
});
