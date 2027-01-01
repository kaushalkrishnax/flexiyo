import 'dart:async';

import 'package:flexiyo/core/layout/breakpoints.dart';
import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/widgets/p2p_transfer/p2p_auto_accept_settings_section.dart';
import 'package:flexiyo/providers/app_lock_provider.dart';
import 'package:flexiyo/providers/app_theme_provider.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/notification_settings_provider.dart';
import 'package:flexiyo/providers/theme_provider.dart';
import 'package:flexiyo/providers/update_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/update_service.dart';
import 'package:flexiyo/services/cutout/ai_pack_service.dart';
import 'package:flexiyo/services/cutout/cutout_model_manager.dart';
import 'package:flexiyo/services/cutout/edge_sam_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/settings/app_lock_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:url_launcher/url_launcher.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.highlightAiPack = false});

  final bool highlightAiPack;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _scrollController = ScrollController();
  final _aiPackKey = GlobalKey();
  bool _aiPackHighlighted = false;

  @override
  void initState() {
    super.initState();
    if (widget.highlightAiPack) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToAndHighlightAiPack();
      });
    }
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlightAiPack && !oldWidget.highlightAiPack) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToAndHighlightAiPack();
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _scrollToAndHighlightAiPack() async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final targetContext = _aiPackKey.currentContext;
    if (targetContext != null && targetContext.mounted) {
      await Scrollable.ensureVisible(
        targetContext,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        alignment: 0.5,
      );
    }
    if (!mounted) return;
    setState(() => _aiPackHighlighted = true);
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (mounted) {
      setState(() => _aiPackHighlighted = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final themeMode = ref.watch(themeModeProvider);
    final appThemePreset = ref.watch(appThemePresetProvider);
    final appLock = ref.watch(appLockProvider);
    final isAuthenticated = authState.isAuthenticated;
    final user = authState.user;

    return PopScope(
      canPop: context.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          context.go(isAuthenticated ? '/inbox' : '/login');
        }
      },
      child: Scaffold(
        appBar: FlexiyoAppBar(
          title: 'Settings',
          fallbackRoute: isAuthenticated ? '/inbox' : '/login',
        ),
        body: SafeArea(
          child: ResponsiveCenter(
            maxWidth: 720,
            child: ListView(
              controller: _scrollController,
              children: [
                if (isAuthenticated && user != null) ...[
                  Material(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: ListTile(
                      leading: const HugeIcon(
                          icon: HugeIcons.strokeRoundedUserAccount),
                      title: const Text(
                        'Flexiyo Accounts',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle:
                          const Text('Account details, security, and profiles'),
                      trailing: const HugeIcon(
                        icon: HugeIcons.strokeRoundedArrowRight01,
                        size: 18,
                      ),
                      onTap: () => context.push('/settings/accounts'),
                    ),
                  ),
                  const Divider(),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    'Profile & Notifications',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                const ListTile(
                  leading: HugeIcon(icon: HugeIcons.strokeRoundedLock),
                  title: Text('Privacy'),
                  subtitle: Text('Encrypted in transit and at rest'),
                ),
                if (authState.activeProfile != null) ...[
                  ListTile(
                    leading: const HugeIcon(icon: HugeIcons.strokeRoundedUser),
                    title: const Text('Profile type'),
                    trailing: DropdownButton<String>(
                      value: authState.activeProfile!.profileType,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(value: 'user', child: Text('User')),
                        DropdownMenuItem(
                            value: 'creator', child: Text('Creator')),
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
                              .updateProfile(
                                  profile.id, {'profile_type': value});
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
                ],
                Builder(
                  builder: (context) {
                    final notifSettings =
                        ref.watch(notificationSettingsProvider);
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
                          subtitle: Text(
                            _notificationAudienceLabel(
                                notifSettings.receiveMode),
                          ),
                          onTap: () => _showNotificationAudienceDialog(
                            context,
                            title: 'Receive message notifications',
                            currentValue: notifSettings.receiveMode,
                            onSelected: notifNotifier.setReceiveMode,
                          ),
                        ),
                        Opacity(
                          opacity: contentEnabled ? 1.0 : 0.45,
                          child: ListTile(
                            enabled: contentEnabled,
                            leading: const HugeIcon(
                                icon: HugeIcons.strokeRoundedMessage02),
                            title: const Text('Show message contents'),
                            subtitle: Text(
                              _notificationAudienceLabel(
                                notifSettings.showContentMode,
                              ),
                            ),
                            onTap: contentEnabled
                                ? () => _showNotificationAudienceDialog(
                                      context,
                                      title: 'Show message contents',
                                      currentValue:
                                          notifSettings.showContentMode,
                                      onSelected:
                                          notifNotifier.setShowContentMode,
                                    )
                                : null,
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
                    'App Look',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                if (isAuthenticated && user != null) ...[
                  ListTile(
                    leading:
                        const HugeIcon(icon: HugeIcons.strokeRoundedMoon02),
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
                  ListTile(
                    leading:
                        const HugeIcon(icon: HugeIcons.strokeRoundedPaintBoard),
                    title: const Text('App Theme'),
                    subtitle: Text(appThemePreset.title),
                    trailing: const HugeIcon(
                      icon: HugeIcons.strokeRoundedArrowRight01,
                      size: 18,
                    ),
                    onTap: () => context.push('/settings/app-theme'),
                  ),
                  ListTile(
                    leading:
                        const HugeIcon(icon: HugeIcons.strokeRoundedLockKey),
                    title: const Text('App Lock'),
                    subtitle: Text(appLockSubtitle(appLock.mode)),
                    onTap: () => showAppLockSheet(context),
                  ),
                ] else ...[
                  ListTile(
                    leading:
                        const HugeIcon(icon: HugeIcons.strokeRoundedMoon02),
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
                ],
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    'Storage & P2P',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                if (isAuthenticated && user != null)
                  const P2pAutoAcceptSettingsSection(showHeader: false),
                AnimatedContainer(
                  key: _aiPackKey,
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    color: _aiPackHighlighted
                        ? Theme.of(context)
                            .colorScheme
                            .primaryContainer
                            .withValues(alpha: 0.55)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: AiPackService.isSupported
                      ? ValueListenableBuilder<AiPackState>(
                          valueListenable: AiPackService.instance.state,
                          builder: (context, aiState, _) {
                            AiPackService.instance.initialize();
                            final isInstalled = aiState is AiPackInstalled;
                            final isInstalling = aiState is AiPackInstalling;
                            final progress =
                                isInstalling ? aiState.progress : 0.0;
                            final subtitle = switch (aiState) {
                              AiPackInstalled() =>
                                'ONNX Runtime & EdgeSAM installed (~67 MB)',
                              AiPackInstalling(:final status) => progress > 0
                                  ? '${status[0].toUpperCase()}${status.substring(1)} ${(progress * 100).round()}%'
                                  : 'Preparing AI Pack...',
                              AiPackError(:final message) => message,
                              AiPackNotInstalled() =>
                                'Required for on-device sticker cutouts (~67 MB)',
                            };
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListTile(
                                  leading: HugeIcon(
                                    icon: isInstalled
                                        ? HugeIcons.strokeRoundedDelete02
                                        : HugeIcons.strokeRoundedDownload04,
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                  ),
                                  title: Text(
                                    isInstalled
                                        ? 'Delete AI Pack'
                                        : 'Install AI Pack',
                                  ),
                                  subtitle: Text(subtitle),
                                  trailing: isInstalling
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : null,
                                  onTap: isInstalling
                                      ? null
                                      : () async {
                                          if (isInstalled) {
                                            final confirmed =
                                                await ConfirmPopup.show(
                                              context,
                                              title: 'Delete AI Pack?',
                                              message:
                                                  'This removes the AI Pack (ONNX Runtime and EdgeSAM models). You can install it again anytime.',
                                              confirmLabel: 'Delete',
                                              cancelLabel: 'Cancel',
                                            );
                                            if (!confirmed || !context.mounted)
                                              return;
                                            try {
                                              await EdgeSamService.instance
                                                  .disposeSessions();
                                              await AiPackService.instance
                                                  .uninstall();
                                              if (!context.mounted) return;
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                const SnackBar(
                                                  content:
                                                      Text('AI Pack deleted'),
                                                ),
                                              );
                                            } catch (e) {
                                              if (!context.mounted) return;
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                    content:
                                                        Text(e.toString())),
                                              );
                                            }
                                          } else {
                                            try {
                                              await AiPackService.instance
                                                  .install();
                                            } catch (e) {
                                              if (!context.mounted) return;
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                    content:
                                                        Text(e.toString())),
                                              );
                                            }
                                          }
                                        },
                                ),
                                if (isInstalling)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 0, 16, 12),
                                    child: LinearProgressIndicator(
                                      value: progress > 0 ? progress : null,
                                    ),
                                  ),
                              ],
                            );
                          },
                        )
                      : ValueListenableBuilder<CutoutPackState>(
                          valueListenable: CutoutModelManager.instance.state,
                          builder: (context, packState, _) {
                            CutoutModelManager.instance.initialize();
                            final isReady = packState is CutoutPackReady;
                            return ListTile(
                              leading: const HugeIcon(
                                  icon: HugeIcons.strokeRoundedDelete02),
                              title: const Text('AI Pack'),
                              subtitle: Text(
                                isReady
                                    ? 'EdgeSAM cutout pack installed (~38 MB)'
                                    : 'Not installed',
                              ),
                              enabled: isReady,
                              onTap: isReady
                                  ? () async {
                                      final confirmed = await ConfirmPopup.show(
                                        context,
                                        title: 'Delete AI Pack?',
                                        message:
                                            'This removes the ~38 MB on-device EdgeSAM cutout models. You can re-download them anytime.',
                                        confirmLabel: 'Delete',
                                        cancelLabel: 'Cancel',
                                      );
                                      if (!confirmed || !context.mounted)
                                        return;
                                      await EdgeSamService.instance
                                          .disposeSessions();
                                      await CutoutModelManager.instance
                                          .deletePack();
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text('AI Pack deleted'),
                                        ),
                                      );
                                    }
                                  : null,
                            );
                          },
                        ),
                ),
                const Divider(),
                FutureBuilder<bool>(
                  future: UpdateService(ref.read(apiServiceProvider))
                      .isPlayDistribution(),
                  builder: (context, snapshot) {
                    if (snapshot.data == true) return const SizedBox.shrink();
                    return ListTile(
                      leading: const HugeIcon(
                        icon: HugeIcons.strokeRoundedSystemUpdate01,
                      ),
                      title: const Text('Check for updates'),
                      subtitle:
                          const Text('Download and install the latest release'),
                      onTap: () {
                        ref
                            .read(updateControllerProvider.notifier)
                            .openUnifiedDialog();
                      },
                    );
                  },
                ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    'About & Legal',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                ListTile(
                  leading:
                      const HugeIcon(icon: HugeIcons.strokeRoundedShield01),
                  title: const Text('Privacy Policy'),
                  onTap: () => launchUrl(
                    Uri.parse('https://flexiyo.kkrx.dev/privacy'),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
                ListTile(
                  leading: const HugeIcon(icon: HugeIcons.strokeRoundedFile01),
                  title: const Text('Terms of Use'),
                  onTap: () => launchUrl(
                    Uri.parse('https://flexiyo.kkrx.dev/terms'),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
                ListTile(
                  leading: const HugeIcon(
                    icon: HugeIcons.strokeRoundedUserShield01,
                  ),
                  title: const Text('Child Safety Standards'),
                  onTap: () => launchUrl(
                    Uri.parse('https://flexiyo.kkrx.dev/child-safety'),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
                ListTile(
                  leading:
                      const HugeIcon(icon: HugeIcons.strokeRoundedDelete02),
                  title: const Text('Delete Account'),
                  subtitle: const Text('Open web account deletion page'),
                  onTap: () => launchUrl(
                    Uri.parse('https://flexiyo.kkrx.dev/delete-account'),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
                if (isAuthenticated) ...[
                  const Divider(),
                  ListTile(
                    leading: const HugeIcon(
                        icon: HugeIcons.strokeRoundedLogOut, color: Colors.red),
                    title: const Text('Log out'),
                    onTap: () async {
                      final confirmed =
                          await _showSingleLogoutDialog(context, ref);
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
        ),
      ),
    );
  }

  String _notificationAudienceLabel(NotificationAudience mode) {
    return switch (mode) {
      NotificationAudience.everyone => 'From everyone',
      NotificationAudience.followers => 'From followers',
      NotificationAudience.disabled => 'Disabled',
    };
  }

  void _showNotificationAudienceDialog(
    BuildContext context, {
    required String title,
    required NotificationAudience currentValue,
    required ValueChanged<NotificationAudience> onSelected,
  }) {
    showAppPopup<void>(
      context: context,
      maxWidth: 380,
      builder: (ctx) => AppPopup(
        title: title,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s12),
          child: RadioGroup<NotificationAudience>(
            groupValue: currentValue,
            onChanged: (mode) {
              if (mode != null) {
                onSelected(mode);
                Navigator.of(ctx).pop();
              }
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: NotificationAudience.values
                  .map(
                    (mode) => RadioListTile<NotificationAudience>(
                      title: Text(_notificationAudienceLabel(mode)),
                      value: mode,
                    ),
                  )
                  .toList(),
            ),
          ),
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

  Future<bool> _showSingleLogoutDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => _LogoutConfirmDialog(ref: ref),
    );
    return result == true;
  }
}

class _LogoutConfirmDialog extends StatefulWidget {
  const _LogoutConfirmDialog({required this.ref});

  final WidgetRef ref;

  @override
  State<_LogoutConfirmDialog> createState() => _LogoutConfirmDialogState();
}

class _LogoutConfirmDialogState extends State<_LogoutConfirmDialog> {
  bool _checkingVault = true;
  bool _recoveryOff = false;

  @override
  void initState() {
    super.initState();
    unawaited(_checkServerRecovery());
  }

  Future<void> _checkServerRecovery() async {
    try {
      final vault =
          await KeyVaultService(widget.ref.read(secureKeysProvider)).getVault();
      if (!mounted) return;
      setState(() {
        _recoveryOff = vault != null && vault['serverRecoveryEnabled'] == false;
        _checkingVault = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _checkingVault = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final message = _recoveryOff
        ? 'Server Recovery is off. Back up your Key Vault passphrase before logging out, or you may lose access to encrypted chats.'
        : 'You will need to sign in again to use Flexiyo.';
    return AlertDialog(
      title: const Text('Log out?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style:
                _recoveryOff ? TextStyle(color: theme.colorScheme.error) : null,
          ),
          if (_checkingVault) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  'Checking Key Vault backup status…',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Log out'),
        ),
      ],
    );
  }
}
