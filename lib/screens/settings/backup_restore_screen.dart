import 'dart:async';

import 'package:flexiyo/core/layout/breakpoints.dart';
import 'package:flexiyo/features/backup/backup_models.dart';
import 'package:flexiyo/features/backup/backup_provider.dart';
import 'package:flexiyo/features/backup/google_drive_backup_client.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/google_sign_in/google_sign_in_button.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

class BackupRestoreScreen extends ConsumerStatefulWidget {
  const BackupRestoreScreen({super.key});

  @override
  ConsumerState<BackupRestoreScreen> createState() =>
      _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends ConsumerState<BackupRestoreScreen> {
  StreamSubscription<GoogleSignInAuthenticationEvent>? _webAuthSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(backupProvider.notifier).load());
      }
    });
    if (kIsWeb) {
      _webAuthSub = GoogleSignIn.instance.authenticationEvents.listen(
        (event) async {
          if (event is! GoogleSignInAuthenticationEventSignIn) return;
          try {
            await GoogleDriveBackupClient.instance.attachWebAccount(event.user);
            if (mounted) {
              await ref.read(backupProvider.notifier).load();
            }
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('$e')),
              );
            }
          }
        },
      );
    }
  }

  @override
  void dispose() {
    _webAuthSub?.cancel();
    super.dispose();
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _formatTimestamp(int? epochMs) {
    if (epochMs == null || epochMs <= 0) return 'Never';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
    return DateFormat('MMM d, y · h:mm a').format(dt);
  }

  String _compatibilityLabel(BackupCompatibility compat) {
    return switch (compat) {
      BackupCompatibility.compatible => 'Compatible',
      BackupCompatibility.needsMigration => 'Auto-migrate',
      BackupCompatibility.unsupportedOlder => 'Too old',
      BackupCompatibility.unsupportedNewer => 'Update app',
    };
  }

  Future<void> _handleBackupTap(BackupState state) async {
    var replace = false;
    final remote = state.remoteBackup;
    if (remote != null && !remote.matchesCurrentVault) {
      final confirmed = await ConfirmPopup.show(
        context,
        title: 'Replace existing backup?',
        message:
            'The backup in Google Drive was encrypted with a different Key Vault. Replace it with a new backup encrypted by your current Key Vault?',
        confirmLabel: 'Replace Backup',
        cancelLabel: 'Cancel',
        destructive: true,
      );
      if (!confirmed || !mounted) return;
      replace = true;
    }
    final result = await ref
        .read(backupProvider.notifier)
        .backUpNow(replaceIncompatibleVault: replace);
    if (!mounted || result == null) return;
    final msg = result.uploadedChunks == 0
        ? 'Backup is already up to date.'
        : 'Backup complete (${result.uploadedChunks} new chunk${result.uploadedChunks == 1 ? '' : 's'}).';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _handleRestoreTap() async {
    final result = await ref.read(backupProvider.notifier).restoreNow();
    if (!mounted || result == null) return;
    if (result.isSuccess) {
      final extra = result.unlockedPurgedVaults > 0
          ? ' · Unlocked ${result.unlockedPurgedVaults} purged vault${result.unlockedPurgedVaults == 1 ? '' : 's'}'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Restored ${result.restoredMessages} messages and ${result.restoredChats} chats$extra.',
          ),
        ),
      );
    }
  }

  Future<void> _handleDisconnectTap() async {
    final confirmed = await ConfirmPopup.show(
      context,
      title: 'Disconnect Google Drive?',
      message:
          'This disconnects Google Drive from this device only. Your encrypted backup files in appDataFolder are kept.',
      confirmLabel: 'Disconnect',
      cancelLabel: 'Cancel',
    );
    if (!confirmed || !mounted) return;
    await ref.read(backupProvider.notifier).disconnectDrive();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(backupProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Backup & Restore',
        fallbackRoute: '/settings',
      ),
      body: ResponsiveCenter(
        maxWidth: 720,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildBackupCard(context, theme, cs, state),
            const SizedBox(height: 16),
            _buildRestoreCard(context, theme, cs, state),
          ],
        ),
      ),
    );
  }

  Widget _buildBackupCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme cs,
    BackupState state,
  ) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedCloudUpload,
                    color: cs.onPrimaryContainer,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Google Drive Backup',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        state.isConnected
                            ? state.connectedAccount!.email
                            : 'Encrypted on-device backup',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (state.isConnected)
                  TextButton(
                    onPressed: state.isBusy ? null : _handleDisconnectTap,
                    child: const Text('Disconnect'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Incrementally backs up your encrypted chats, messages, chat settings, and profiles directly to your hidden Google Drive appDataFolder. Notes and media files are excluded.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Last Backup',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          state.lastBackupAtMs != null
                              ? '${_formatTimestamp(state.lastBackupAtMs)} · ${_formatBytes(state.lastBackupBytes)}'
                              : 'No local backup yet',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        if (state.lastBackupStatus != null)
                          Text(
                            state.lastBackupStatus!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  DropdownButton<BackupFrequency>(
                    value: state.frequency,
                    underline: const SizedBox.shrink(),
                    items: BackupFrequency.values
                        .map(
                          (freq) => DropdownMenuItem(
                            value: freq,
                            child: Text(
                              freq.label,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: state.isBusy
                        ? null
                        : (value) {
                            if (value != null) {
                              ref
                                  .read(backupProvider.notifier)
                                  .setFrequency(value);
                            }
                          },
                  ),
                ],
              ),
            ),
            if (state.isBackingUp) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: state.progress > 0 ? state.progress : null,
              ),
              if (state.statusText != null) ...[
                const SizedBox(height: 6),
                Text(
                  state.statusText!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ],
            if (state.errorMessage != null && !state.isRestoring) ...[
              const SizedBox(height: 10),
              Text(
                state.errorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
              ),
            ],
            const SizedBox(height: 16),
            if (!state.isConnected)
              kIsWeb
                  ? GoogleSignInButton(
                      busy: state.isBusy,
                      onResult: (_) async {},
                      onError: (e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('$e')),
                        );
                      },
                    )
                  : FilledButton.icon(
                      onPressed: state.isBusy
                          ? null
                          : () =>
                              ref.read(backupProvider.notifier).connectDrive(),
                      icon: const HugeIcon(
                        icon: HugeIcons.strokeRoundedGoogleDrive,
                        size: 18,
                      ),
                      label: Text(
                        state.isConnecting
                            ? 'Connecting...'
                            : 'Connect Google Drive',
                      ),
                    )
            else
              FilledButton.icon(
                onPressed: state.isBusy ? null : () => _handleBackupTap(state),
                icon: const HugeIcon(
                  icon: HugeIcons.strokeRoundedCloudUpload,
                  size: 18,
                ),
                label:
                    Text(state.isBackingUp ? 'Backing Up...' : 'Back Up Now'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRestoreCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme cs,
    BackupState state,
  ) {
    final remote = state.remoteBackup;
    final hasMismatch = remote != null && !remote.matchesCurrentVault;
    final isIncompatible = remote != null &&
        (remote.compatibility == BackupCompatibility.unsupportedOlder ||
            remote.compatibility == BackupCompatibility.unsupportedNewer);
    final canRestore =
        state.isConnected && remote != null && !isIncompatible && !hasMismatch;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: hasMismatch
              ? cs.error.withValues(alpha: 0.4)
              : cs.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color:
                        hasMismatch ? cs.errorContainer : cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedCloudDownload,
                    color: hasMismatch
                        ? cs.onErrorContainer
                        : cs.onSecondaryContainer,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Restore Backup',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: hasMismatch ? cs.error : null,
                        ),
                      ),
                      Text(
                        'Merge & deduplicate into this device',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (state.isConnected)
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: state.isBusy || state.isCheckingRemote
                        ? null
                        : () => ref
                            .read(backupProvider.notifier)
                            .checkRemoteBackup(interactive: true),
                    icon: const HugeIcon(
                      icon: HugeIcons.strokeRoundedRefresh,
                      size: 18,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Restores backed-up messages, chats, settings, and profiles without duplicating existing records. Matching purged Key Vaults are unlocked automatically when a saved passphrase is present.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            if (!state.isConnected)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Connect Google Drive above to detect available backups.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              )
            else if (state.isCheckingRemote)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              )
            else if (remote == null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'No backup found in this Google Drive account.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              )
            else
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: hasMismatch
                      ? cs.errorContainer.withValues(alpha: 0.45)
                      : cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _formatTimestamp(remote.envelope.updatedAtMs),
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '${_formatBytes(remote.envelope.approxSizeBytes)} · App v${remote.envelope.appVersion} · Schema v${remote.envelope.schemaVersion}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          if (hasMismatch)
                            Text(
                              'Encrypted with a different Key Vault or account.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.error,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Chip(
                      label: Text(
                        hasMismatch
                            ? 'VAULT MISMATCH'
                            : _compatibilityLabel(remote.compatibility)
                                .toUpperCase(),
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (state.isRestoring) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: state.progress > 0 ? state.progress : null,
              ),
              if (state.statusText != null) ...[
                const SizedBox(height: 6),
                Text(
                  state.statusText!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ],
            if (state.lastRestoreResult != null &&
                !state.lastRestoreResult!.isSuccess) ...[
              const SizedBox(height: 10),
              Text(
                state.lastRestoreResult!.errorMessage ?? 'Restore failed.',
                style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: state.isBusy || !canRestore ? null : _handleRestoreTap,
              icon: const HugeIcon(
                icon: HugeIcons.strokeRoundedCloudDownload,
                size: 18,
              ),
              label: Text(state.isRestoring ? 'Restoring...' : 'Restore'),
            ),
          ],
        ),
      ),
    );
  }
}
