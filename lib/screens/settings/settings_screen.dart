import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/notification_settings_provider.dart';
import 'package:flexiyo/providers/theme_provider.dart';
import 'package:flexiyo/providers/update_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/cutout/cutout_model_manager.dart';
import 'package:flexiyo/services/cutout/edge_sam_service.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);
    final themeMode = ref.watch(themeModeProvider);
    final isAuthenticated = authState.isAuthenticated;
    final user = authState.user;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        leading: IconButton(
          icon: const HugeIcon(icon: HugeIcons.strokeRoundedArrowLeft01),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(isAuthenticated ? '/chats' : '/login');
            }
          },
          tooltip: 'Back',
        ),
      ),
      body: SafeArea(
        child: ListView(
          children: [
            if (isAuthenticated && user != null) ...[
              Material(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: ListTile(
                  leading: const HugeIcon(icon: HugeIcons.strokeRoundedUserAccount),
                  title: const Text(
                    'Flexiyo Accounts',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text('Account details, security, and profiles'),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  onTap: () => context.push('/settings/accounts'),
                ),
              ),
              Divider(
                height: 1,
                color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.4),
              ),
              ListTile(
                leading: const HugeIcon(icon: HugeIcons.strokeRoundedUserCircle),
                title: const Text('Account'),
                subtitle: Text(
                  () {
                    final handle =
                        ref.watch(authProvider).activeProfile?.username ?? 'User';
                    return user.emailVerified
                        ? (user.email != null ? '$handle • ${user.email}' : handle)
                        : '$handle • Tap to verify email';
                  }(),
                ),
                onTap: () => context.push('/settings/verify-email'),
                trailing: user.emailVerified
                    ? null
                    : Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.outlineVariant,
                          ),
                        ),
                        child: Text(
                          'User not verified',
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: Theme.of(context).colorScheme.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                        ),
                      ),
              ),
              const ListTile(
                leading: HugeIcon(icon: HugeIcons.strokeRoundedLock),
                title: Text('Privacy'),
                subtitle: Text('End-to-end encryption is enabled by the client.'),
              ),
              ListTile(
                leading: const HugeIcon(
                    icon: HugeIcons.strokeRoundedComputerPhoneSync),
                title: const Text('Linked devices'),
                subtitle: const Text('Pair a device or revoke access'),
                onTap: () => context.push('/settings/devices'),
              ),
            ] else ...[
              ListTile(
                leading: const HugeIcon(
                    icon: HugeIcons.strokeRoundedQrCode),
                title: const Text('Pair device'),
                subtitle: const Text(
                    'Link this device using a QR or manual code from a trusted device'),
                onTap: () => context.push('/settings/devices/scan'),
              ),
            ],
            ListTile(
              leading: const HugeIcon(icon: HugeIcons.strokeRoundedMoon02),
              title: const Text('Appearance'),
              subtitle: Text(
                themeMode == ThemeMode.system
                    ? 'Follow system theme'
                    : (themeMode == ThemeMode.light
                        ? 'Light mode'
                        : 'Dark mode'),
              ),
              onTap: () => _showThemeDialog(context, ref, themeMode),
            ),
            const Divider(),
            if (authState.activeProfile != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'Profile',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              ListTile(
                leading: const HugeIcon(icon: HugeIcons.strokeRoundedUser),
                title: const Text('Profile type'),
                trailing: DropdownButton<String>(
                  value: authState.activeProfile!.profileType,
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: 'user', child: Text('User')),
                    DropdownMenuItem(value: 'creator', child: Text('Creator')),
                    DropdownMenuItem(
                        value: 'business', child: Text('Business')),
                  ],
                  onChanged: (value) async {
                    if (value == null) return;
                    final profile = authState.activeProfile;
                    if (profile == null) return;
                    try {
                      final updated = await ref
                          .read(apiServiceProvider)
                          .updateProfile(profile.id, {'profile_type': value});
                      ref
                          .read(authProvider.notifier)
                          .updateCachedProfile(updated);
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(e.toString())),
                        );
                      }
                    }
                  },
                ),
              ),
              SwitchListTile(
                secondary:
                    const HugeIcon(icon: HugeIcons.strokeRoundedLockKey),
                title: const Text('Private Account'),
                subtitle: const Text(
                  'Only approved followers can message you',
                ),
                value: authState.activeProfile!.isPrivate,
                onChanged: (value) async {
                  final profile = authState.activeProfile;
                  if (profile == null) return;
                  try {
                    final updated = await ref
                        .read(apiServiceProvider)
                        .updateProfile(profile.id, {'is_private': value});
                    ref
                        .read(authProvider.notifier)
                        .updateCachedProfile(updated);
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(e.toString())),
                      );
                    }
                  }
                },
              ),
              const Divider(),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                'Notifications',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            Builder(
              builder: (context) {
                final notifSettings = ref.watch(notificationSettingsProvider);
                final notifNotifier =
                    ref.read(notificationSettingsProvider.notifier);
                final contentEnabled = notifSettings.receiveMode !=
                    NotificationAudience.disabled;
                return Column(
                  children: [
                    ListTile(
                      leading: const HugeIcon(
                          icon: HugeIcons.strokeRoundedNotification01),
                      title: const Text('Receive message notifications'),
                      trailing: _NotificationDropdown(
                        value: notifSettings.receiveMode,
                        enabled: true,
                        onChanged: notifNotifier.setReceiveMode,
                      ),
                    ),
                    Opacity(
                      opacity: contentEnabled ? 1.0 : 0.45,
                      child: ListTile(
                        enabled: contentEnabled,
                        leading: const HugeIcon(
                            icon: HugeIcons.strokeRoundedMessage02),
                        title: const Text('Show message contents'),
                        trailing: _NotificationDropdown(
                          value: notifSettings.showContentMode,
                          enabled: contentEnabled,
                          onChanged: notifNotifier.setShowContentMode,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                'Storage',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            ValueListenableBuilder<CutoutPackState>(
              valueListenable: CutoutModelManager.instance.state,
              builder: (context, packState, _) {
                CutoutModelManager.instance.initialize();
                final isReady = packState is CutoutPackReady;
                return ListTile(
                  leading: const HugeIcon(icon: HugeIcons.strokeRoundedDelete02),
                  title: const Text('Delete Cutout Pack'),
                  subtitle: Text(
                    isReady
                        ? 'EdgeSAM sticker cutout pack installed (~38 MB)'
                        : 'Not installed',
                  ),
                  enabled: isReady,
                  onTap: isReady
                      ? () async {
                          final confirmed = await ConfirmPopup.show(
                            context,
                            title: 'Delete Cutout Pack?',
                            message:
                                'This removes the ~38 MB on-device EdgeSAM cutout models. You can re-download them anytime.',
                            confirmLabel: 'Delete',
                            cancelLabel: 'Cancel',
                          );
                          if (!confirmed || !context.mounted) return;
                          await EdgeSamService.instance.disposeSessions();
                          await CutoutModelManager.instance.deletePack();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Cutout pack deleted'),
                            ),
                          );
                        }
                      : null,
                );
              },
            ),
            const Divider(),
            ListTile(
              leading:
                  const HugeIcon(icon: HugeIcons.strokeRoundedSystemUpdate01),
              title: const Text('Check for updates'),
              subtitle: const Text('Download and install the latest release'),
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                final controller = ref.read(updateControllerProvider.notifier);
                await controller.checkManually();
                final state = ref.read(updateControllerProvider);
                if (!context.mounted) return;
                if (state.updateAvailable) {
                  controller.openUpdateDialog();
                } else {
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Flexiyo is up to date')),
                  );
                }
              },
            ),
            if (isAuthenticated) ...[
              const Divider(),
              ListTile(
                leading: const HugeIcon(
                    icon: HugeIcons.strokeRoundedLogOut, color: Colors.red),
                title: const Text('Log out'),
                onTap: () async {
                  final confirmed = await _showLogoutDialog(context);
                  if (!confirmed || !context.mounted) return;
                  await ref.read(authProvider.notifier).logout();
                  if (context.mounted) {
                    context.go('/login');
                  }
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _showThemeDialog(
    BuildContext context,
    WidgetRef ref,
    ThemeMode currentMode,
  ) {
    showAppPopup<void>(
      context: context,
      maxWidth: 380,
      builder: (ctx) => AppPopup(
        title: 'Choose theme',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s12),
          child: RadioGroup<ThemeMode>(
            groupValue: currentMode,
            onChanged: (mode) {
              if (mode != null) {
                ref.read(themeModeProvider.notifier).setThemeMode(mode);
                Navigator.of(ctx).pop();
              }
            },
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<ThemeMode>(
                  title: Text('System default'),
                  value: ThemeMode.system,
                ),
                RadioListTile<ThemeMode>(
                  title: Text('Light mode'),
                  value: ThemeMode.light,
                ),
                RadioListTile<ThemeMode>(
                  title: Text('Dark mode'),
                  value: ThemeMode.dark,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Confirmation prompt shown before signing out.
  Future<bool> _showLogoutDialog(BuildContext context) {
    return ConfirmPopup.show(
      context,
      title: 'Log out?',
      message: 'You will need to sign in again to use Flexiyo.',
      confirmLabel: 'Log out',
      cancelLabel: 'Cancel',
    );
  }
}

class _NotificationDropdown extends StatelessWidget {
  final NotificationAudience value;
  final bool enabled;
  final ValueChanged<NotificationAudience> onChanged;

  const _NotificationDropdown({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  String _label(NotificationAudience mode) {
    return switch (mode) {
      NotificationAudience.everyone => 'From everyone',
      NotificationAudience.followers => 'From followers',
      NotificationAudience.disabled => 'Disabled',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<NotificationAudience>(
          value: value,
          isDense: true,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          onChanged: enabled
              ? (next) {
                  if (next != null) onChanged(next);
                }
              : null,
          items: NotificationAudience.values
              .map(
                (mode) => DropdownMenuItem<NotificationAudience>(
                  value: mode,
                  child: Text(_label(mode)),
                ),
              )
              .toList(),
        ),
      ),
    );
  }
}
