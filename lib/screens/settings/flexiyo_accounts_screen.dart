import 'dart:async';

import 'package:flexiyo/core/layout/breakpoints.dart';
import 'package:flexiyo/providers/accounts_provider.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/settings/accounts_skeleton.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class FlexiyoAccountsScreen extends ConsumerStatefulWidget {
  const FlexiyoAccountsScreen({super.key});

  @override
  ConsumerState<FlexiyoAccountsScreen> createState() =>
      _FlexiyoAccountsScreenState();
}

class _FlexiyoAccountsScreenState extends ConsumerState<FlexiyoAccountsScreen> {
  final _accountNameCtrl = TextEditingController();

  String? _dob;
  bool _syncedControllers = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(accountsProvider.notifier).load());
    });
  }

  @override
  void dispose() {
    _accountNameCtrl.dispose();
    super.dispose();
  }

  void _syncFromState(Map<String, dynamic> account) {
    if (_syncedControllers || account.isEmpty) return;
    _syncedControllers = true;
    _accountNameCtrl.text = (account['account_name'] as String?) ?? '';
    _dob = account['dob'] as String?;
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  Future<void> _saveDetails(String currentEmail) async {
    try {
      await ref.read(accountsProvider.notifier).saveDetails(
            accountName: _accountNameCtrl.text.trim(),
            dob: _dob ?? '',
            email: currentEmail,
          );
      _syncedControllers = false;
      _showSnack('Account details saved');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _pickDob(String currentEmail) async {
    final initial = DateTime.tryParse(_dob ?? '') ?? DateTime(2000, 1, 1);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1920),
      lastDate: DateTime.now(),
    );
    if (picked == null) return;
    final formatted =
        '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    setState(() => _dob = formatted);
    await _saveDetails(currentEmail);
  }

  Future<void> _toggleAccountDeletion(bool isScheduled) async {
    if (!isScheduled) {
      final confirmed = await ConfirmPopup.show(
        context,
        title: 'Delete Account',
        message:
            'Your Flexiyo Account and all owned profiles will be permanently deleted in 30 days. You can cancel anytime during the grace period.',
        confirmLabel: 'Schedule Deletion',
        cancelLabel: 'Cancel',
        destructive: true,
      );
      if (!confirmed) return;
    }
    try {
      await ref.read(accountsProvider.notifier).toggleDeletion(isScheduled);
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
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

  Widget _buildSectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Text(
        title.toUpperCase(),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final state = ref.watch(accountsProvider);
    _syncFromState(state.account);

    final primaryEmail = ((state.account['email'] as String?) ?? '').trim();
    final hasPrimary = primaryEmail.isNotEmpty;
    final deletionScheduledAt = state.account['deletion_scheduled_at'] as int?;
    final quota =
        (state.account['profile_quota'] as int?) ?? (hasPrimary ? 3 : 1);

    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Flexiyo Accounts',
        fallbackRoute: '/settings',
      ),
      body: ResponsiveCenter(
        maxWidth: 720,
        child: state.isLoading
            ? const AccountsSkeleton()
            : state.error != null && state.account.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(state.error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () =>
                              ref.read(accountsProvider.notifier).load(),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: () {
                      _syncedControllers = false;
                      return ref.read(accountsProvider.notifier).load();
                    },
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 36),
                      children: [
                        if (state.isBusy)
                          const Padding(
                            padding: EdgeInsets.symmetric(
                                horizontal: 16, vertical: 6),
                            child: SkeletonBox(height: 4),
                          ),
                        _buildSectionHeader(context, 'Account'),
                        ListTile(
                          leading: const HugeIcon(
                            icon: HugeIcons.strokeRoundedMail01,
                          ),
                          title: const Text('Manage Emails'),
                          subtitle: Text(
                            hasPrimary
                                ? primaryEmail
                                : 'Add & verify primary and recovery emails',
                          ),
                          trailing: const HugeIcon(
                            icon: HugeIcons.strokeRoundedArrowRight01,
                            size: 18,
                          ),
                          onTap: () =>
                              context.push('/settings/accounts/emails'),
                        ),
                        ListTile(
                          leading: const HugeIcon(
                            icon: HugeIcons.strokeRoundedUserGroup,
                          ),
                          title: const Text('Manage Profiles'),
                          subtitle: Text(
                            '${state.profiles.length} of $quota profiles used',
                          ),
                          trailing: const HugeIcon(
                            icon: HugeIcons.strokeRoundedArrowRight01,
                            size: 18,
                          ),
                          onTap: () =>
                              context.push('/settings/accounts/profiles'),
                        ),
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Builder(
                                builder: (context) {
                                  final savedName =
                                      ((state.account['account_name']
                                                  as String?) ??
                                              '')
                                          .trim();
                                  final nameDirty =
                                      _accountNameCtrl.text.trim() != savedName;
                                  return TextField(
                                    controller: _accountNameCtrl,
                                    onChanged: (_) => setState(() {}),
                                    decoration: InputDecoration(
                                      labelText: 'Display Name',
                                      border: const OutlineInputBorder(),
                                      suffixIcon: nameDirty
                                          ? TextButton(
                                              onPressed: state.isBusy
                                                  ? null
                                                  : () => _saveDetails(
                                                      primaryEmail),
                                              child: const Text(
                                                'SAVE',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            )
                                          : null,
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(height: 12),
                              InkWell(
                                onTap: state.isBusy
                                    ? null
                                    : () => _pickDob(primaryEmail),
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Date of Birth',
                                    border: OutlineInputBorder(),
                                    suffixIcon: Icon(
                                      Icons.calendar_today_rounded,
                                      size: 18,
                                    ),
                                  ),
                                  child: Text(_dob ?? 'Select date'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        _buildSectionHeader(context, 'Privacy & Security'),
                        ListTile(
                          leading: const HugeIcon(
                              icon: HugeIcons.strokeRoundedLockPassword),
                          title: const Text('Change Password'),
                          subtitle: const Text('Update your account password'),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant,
                          ),
                          onTap: () =>
                              context.push('/settings/change-password'),
                        ),
                        ListTile(
                          leading: const HugeIcon(
                            icon: HugeIcons.strokeRoundedKey01,
                          ),
                          title: const Text('Key Vault'),
                          subtitle:
                              const Text('Manage passphrase and recovery'),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant,
                          ),
                          onTap: () =>
                              context.push('/settings/vault/passphrase'),
                        ),
                        ListTile(
                          leading: const HugeIcon(
                            icon: HugeIcons.strokeRoundedComputerPhoneSync,
                          ),
                          title: const Text('Logged In Devices'),
                          subtitle:
                              const Text('Pair a device or revoke access'),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant,
                          ),
                          onTap: () =>
                              context.push('/settings/logged-in-devices'),
                        ),
                        ListTile(
                          leading: const HugeIcon(
                              icon: HugeIcons.strokeRoundedArchive),
                          title: const Text('Download & Reset Account'),
                          subtitle: const Text('Save an export or reset data'),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant,
                          ),
                          onTap: () => context.push('/settings/account-data'),
                        ),
                        if (!kIsWeb)
                          ListTile(
                            leading: const HugeIcon(
                                icon: HugeIcons.strokeRoundedClock01),
                            title: const Text('Time Machine'),
                            subtitle:
                                const Text('Browse an exported backup offline'),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              color: cs.onSurfaceVariant,
                            ),
                            onTap: () => context.push('/settings/time-machine'),
                          ),
                        if (deletionScheduledAt != null)
                          Container(
                            margin: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 6),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: cs.errorContainer.withValues(alpha: 0.4),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Account deletion scheduled (${_formatRemainingDays(deletionScheduledAt)})',
                                  ),
                                ),
                                TextButton(
                                  onPressed: state.isBusy
                                      ? null
                                      : () => _toggleAccountDeletion(true),
                                  child: const Text('Cancel Deletion'),
                                ),
                              ],
                            ),
                          )
                        else
                          ListTile(
                            leading: HugeIcon(
                              icon: HugeIcons.strokeRoundedDelete02,
                              color: cs.error,
                            ),
                            title: Text(
                              'Delete Account',
                              style: TextStyle(color: cs.error),
                            ),
                            subtitle:
                                const Text('Permanently delete after 30 days'),
                            onTap: state.isBusy
                                ? null
                                : () => _toggleAccountDeletion(false),
                          ),
                      ],
                    ),
                  ),
      ),
    );
  }
}
