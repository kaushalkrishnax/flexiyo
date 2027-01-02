import 'package:flexiyo/core/layout/breakpoints.dart';
import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/providers/accounts_provider.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/common/flexiyo_gap.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class ManageProfilesScreen extends ConsumerStatefulWidget {
  const ManageProfilesScreen({super.key});

  @override
  ConsumerState<ManageProfilesScreen> createState() =>
      _ManageProfilesScreenState();
}

class _ManageProfilesScreenState extends ConsumerState<ManageProfilesScreen> {
  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  String _formatRemainingDays(int? epochSeconds) {
    if (epochSeconds == null) return '';
    final diff = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000)
        .difference(DateTime.now());
    final days = diff.inDays.clamp(0, 999);
    if (days > 0) return '$days day${days == 1 ? '' : 's'} remaining';
    final hours = diff.inHours.clamp(0, 24);
    return '$hours hour${hours == 1 ? '' : 's'} remaining';
  }

  Future<void> _createNewProfileDialog() async {
    final usernameCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final created = await showAppPopup<bool>(
      context: context,
      maxWidth: 440,
      builder: (ctx) => AppPopup(
        title: 'Create profile',
        showCloseButton: false,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Create'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: usernameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Username',
                  prefixText: '@',
                  border: OutlineInputBorder(),
                ),
              ),
              const FlexiyoGap.v(FlexiyoSpacing.s12),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Display name',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (created != true) return;

    try {
      await ref.read(accountsProvider.notifier).createProfile(
            username: usernameCtrl.text.trim().toLowerCase(),
            name: nameCtrl.text.trim().isEmpty ? null : nameCtrl.text.trim(),
          );
      _showSnack('Profile created');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _transferProfileDialog(String profileId, String username) async {
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final ok = await showAppPopup<bool>(
      context: context,
      maxWidth: 440,
      builder: (ctx) => AppPopup(
        title: 'Transfer @$username',
        showCloseButton: false,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Transfer'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Enter the verified primary email of the destination Flexiyo Account and your current password.',
                style: TextStyle(height: 1.4),
              ),
              const FlexiyoGap.v(FlexiyoSpacing.s12),
              TextField(
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Destination email',
                  border: OutlineInputBorder(),
                ),
              ),
              const FlexiyoGap.v(FlexiyoSpacing.s12),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Your password',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;

    try {
      await ref.read(accountsProvider.notifier).transferProfile(
            profileId: profileId,
            targetEmail: emailCtrl.text.trim(),
            password: passCtrl.text,
          );
      _showSnack('Profile ownership transferred');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _openProfileMenu(
    BuildContext anchorContext, {
    required String id,
    required String username,
    required bool isActive,
    required bool isMounted,
    required bool isDeactivated,
    required bool isDeleting,
  }) async {
    final profiles = ref.read(accountsProvider).profiles;
    final hasOtherMounted = profiles.any(
      (p) =>
          p['id'] != id &&
          p['is_mounted'] == true &&
          p['deactivated_at'] == null,
    );
    final action = await showFlexiyoContextMenu(
      context: context,
      anchor: FlexiyoContextMenuAnchor.fromContext(anchorContext),
      align: FlexiyoContextMenuAlign.right,
      items: [
        if (!isActive)
          const FlexiyoContextMenuItem(
            id: 'switch',
            label: 'Switch to profile',
            icon: HugeIcons.strokeRoundedUserSwitch,
          ),
        if (!(isActive && isMounted && !hasOtherMounted))
          FlexiyoContextMenuItem(
            id: isMounted ? 'unmount' : 'mount',
            label:
                isMounted ? 'Log out of this device' : 'Log in on this device',
            icon: isMounted
                ? HugeIcons.strokeRoundedLogout02
                : HugeIcons.strokeRoundedSmartPhone01,
          ),
        FlexiyoContextMenuItem(
          id: isDeactivated ? 'reactivate' : 'deactivate',
          label: isDeactivated ? 'Reactivate profile' : 'Deactivate profile',
          icon: isDeactivated
              ? HugeIcons.strokeRoundedPlay
              : HugeIcons.strokeRoundedPause,
        ),
        const FlexiyoContextMenuItem(
          id: 'transfer',
          label: 'Transfer ownership',
          icon: HugeIcons.strokeRoundedArrowDataTransferHorizontal,
        ),
        FlexiyoContextMenuItem(
          id: isDeleting ? 'cancel_delete' : 'schedule_delete',
          label: isDeleting
              ? 'Cancel scheduled deletion'
              : 'Schedule 30d deletion',
          icon: HugeIcons.strokeRoundedDelete02,
          destructive: !isDeleting,
        ),
      ],
    );
    if (action == null || !mounted) return;
    if (action == 'transfer') {
      await _transferProfileDialog(id, username);
      return;
    }
    if (action == 'deactivate') {
      final confirmed = await ConfirmPopup.show(
        context,
        title: 'Deactivate profile?',
        message:
            'Your profile @$username will be hidden and logged out on all devices. Log back in anytime to reactivate it.',
        confirmLabel: 'Deactivate',
        cancelLabel: 'Cancel',
        destructive: true,
      );
      if (!confirmed || !mounted) return;
    }
    try {
      await ref.read(accountsProvider.notifier).runProfileAction(id, action);
      if (!mounted) return;
      if (action == 'switch') {
        _showSnack('Switched to @$username');
      } else if (action == 'deactivate') {
        final activeId = ref.read(authProvider).activeProfile?.id;
        if (activeId == null) {
          context.go('/login');
        }
      }
    } catch (e) {
      if (mounted) _showSnack(e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final state = ref.watch(accountsProvider);
    final activeProfileId = ref.watch(authProvider).activeProfile?.id;
    final hasPrimary =
        ((state.account['email'] as String?) ?? '').trim().isNotEmpty;
    final quota =
        (state.account['profile_quota'] as int?) ?? (hasPrimary ? 3 : 1);

    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Manage Profiles',
        fallbackRoute: '/settings/accounts',
      ),
      body: ResponsiveCenter(
        maxWidth: 720,
        child: RefreshIndicator(
          onRefresh: () => ref.read(accountsProvider.notifier).load(),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'PROFILES (${state.profiles.length} of $quota)',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                          ),
                    ),
                  ),
                  if (state.profiles.length < quota)
                    FilledButton.tonalIcon(
                      onPressed: _createNewProfileDialog,
                      icon: const HugeIcon(
                        icon: HugeIcons.strokeRoundedPlusSign,
                        size: 18,
                      ),
                      label: const Text('New Profile'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              ...state.profiles.map((p) {
                final id = p['id'] as String;
                final username = (p['username'] as String?) ?? 'user';
                final avatarUrl = p['avatar_url'] as String?;
                final isActive = id == activeProfileId;
                final isMounted = p['is_mounted'] == true;
                final deactivatedAt = p['deactivated_at'] as int?;
                final profileDelAt = p['deletion_scheduled_at'] as int?;

                final statusParts = <String>[
                  if (isActive) 'Active',
                  if (isMounted) 'Logged in',
                  if (deactivatedAt != null) 'Deactivated',
                  if (profileDelAt != null)
                    'Deleting (${_formatRemainingDays(profileDelAt)})',
                ];

                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 5),
                  child: ListTile(
                    contentPadding: const EdgeInsets.only(left: 16, right: 4),
                    leading: CachedAvatar(
                      url: avatarUrl,
                      size: 42,
                      fallbackText: username,
                    ),
                    title: Text(
                      '@$username',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      statusParts.isEmpty ? 'Ready' : statusParts.join(' • '),
                    ),
                    trailing: Builder(
                      builder: (btnCtx) => IconButton(
                        icon: const HugeIcon(
                          icon: HugeIcons.strokeRoundedMoreVertical,
                          size: 24,
                        ),
                        onPressed: state.isBusy
                            ? null
                            : () => _openProfileMenu(
                                  btnCtx,
                                  id: id,
                                  username: username,
                                  isActive: isActive,
                                  isMounted: isMounted,
                                  isDeactivated: deactivatedAt != null,
                                  isDeleting: profileDelAt != null,
                                ),
                        tooltip: 'Profile options',
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }
}
