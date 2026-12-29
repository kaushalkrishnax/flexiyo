import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/providers/accounts_provider.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/screens/settings/manage_emails_screen.dart';
import 'package:flexiyo/screens/settings/manage_profiles_screen.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/settings/accounts_skeleton.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class FlexiyoAccountsScreen extends ConsumerStatefulWidget {
  const FlexiyoAccountsScreen({super.key});

  @override
  ConsumerState<FlexiyoAccountsScreen> createState() =>
      _FlexiyoAccountsScreenState();
}

class _FlexiyoAccountsScreenState extends ConsumerState<FlexiyoAccountsScreen> {
  final _accountNameCtrl = TextEditingController();
  final _passwordOtpCtrl = TextEditingController();
  final _newPasswordCtrl = TextEditingController();

  String? _dob;
  bool _syncedControllers = false;
  bool _showPasswordResetBox = false;
  bool _obscureNewPassword = true;
  int _passwordOtpSecondsLeft = 0;
  Timer? _passwordOtpTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(accountsProvider.notifier).load());
    });
  }

  @override
  void dispose() {
    _passwordOtpTimer?.cancel();
    _accountNameCtrl.dispose();
    _passwordOtpCtrl.dispose();
    _newPasswordCtrl.dispose();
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

  void _startPasswordTimer(int seconds) {
    _passwordOtpTimer?.cancel();
    setState(() => _passwordOtpSecondsLeft = seconds);
    _passwordOtpTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_passwordOtpSecondsLeft <= 1) {
        timer.cancel();
        setState(() => _passwordOtpSecondsLeft = 0);
      } else {
        setState(() => _passwordOtpSecondsLeft--);
      }
    });
  }

  Future<void> _requestPasswordOtp() async {
    try {
      final res =
          await ref.read(accountsProvider.notifier).requestPasswordOtp();
      final ttl = (res['ttl_seconds'] as int?) ?? 300;
      if (!mounted) return;
      setState(() => _showPasswordResetBox = true);
      _startPasswordTimer(ttl);
      _showSnack('Password OTP sent to ${res['email']}');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _changePassword() async {
    final newPassword = _newPasswordCtrl.text;
    try {
      await ref.read(accountsProvider.notifier).changePassword(
            otp: _passwordOtpCtrl.text.trim(),
            newPassword: newPassword,
          );
      final userId = ref.read(authProvider).user?.id;
      if (userId != null && userId.isNotEmpty) {
        final vaultService = KeyVaultService(ref.read(secureKeysProvider));
        final mk = await vaultService.readMasterKey(userId: userId);
        if (mk != null) {
          try {
            final vault = await vaultService.getVault();
            if (vault?['serverRecoveryEnabled'] == true) {
              final prepared =
                  await vaultService.prepareRecovery(password: newPassword);
              final pepper = KeyVaultCrypto.decodeBase64Url(
                prepared['perUserPepper'] as String,
              );
              try {
                final recoveryBlob =
                    await KeyVaultCrypto.wrapMasterKeyForRecovery(
                  userId: userId,
                  masterKey: mk,
                  password: newPassword,
                  perUserPepper: pepper,
                );
                await vaultService.commitRecovery(
                  pepperTicket: prepared['pepperTicket'] as String,
                  recoveryBlob: recoveryBlob,
                  password: newPassword,
                );
              } finally {
                KeyVaultCrypto.zeroBytes(pepper);
              }
            }
          } catch (_) {
          } finally {
            KeyVaultCrypto.zeroBytes(mk);
          }
        }
      }
      _passwordOtpTimer?.cancel();
      _passwordOtpCtrl.clear();
      _newPasswordCtrl.clear();
      if (!mounted) return;
      setState(() {
        _showPasswordResetBox = false;
        _passwordOtpSecondsLeft = 0;
      });
      _showSnack('Password updated and other sessions revoked');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _downloadMyData() async {
    try {
      final serverExport =
          await ref.read(apiServiceProvider).exportAccountData();
      final db = await LocalDb.instance.db;
      final localMessages = await db.query(
        'messages',
        columns: [
          'id',
          'chat_id',
          'sender_id',
          'decrypted_text',
          'message_type',
          'created_at',
        ],
        orderBy: 'created_at DESC',
        limit: 5000,
      );
      final combined = {
        ...serverExport,
        'local_decrypted_messages': localMessages,
      };
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/flexiyo_account_export_${DateTime.now().millisecondsSinceEpoch}.json',
      );
      await file
          .writeAsString(const JsonEncoder.withIndent('  ').convert(combined));
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: 'Flexiyo Account Data Export',
        ),
      );
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _toggleAccountReset(bool isScheduled) async {
    if (!isScheduled) {
      final confirmed = await ConfirmPopup.show(
        context,
        title: 'Reset Account Data',
        message:
            'Your chats and messages will be scheduled for permanent reset in 15 days. You can cancel anytime before then.',
        confirmLabel: 'Schedule Reset',
        cancelLabel: 'Cancel',
        destructive: true,
      );
      if (!confirmed) return;
    }
    try {
      await ref.read(accountsProvider.notifier).toggleReset(isScheduled);
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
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

  String _formatLastSeen(int? epochSeconds) {
    if (epochSeconds == null || epochSeconds <= 0) return 'Last seen unknown';
    final diff = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000),
    );
    if (diff.inMinutes < 2) return 'Last seen just now';
    if (diff.inMinutes < 60) {
      final m = diff.inMinutes;
      return 'Last seen $m ${m == 1 ? 'minute' : 'minutes'} ago';
    }
    if (diff.inHours < 24) {
      final h = diff.inHours;
      return 'Last seen $h ${h == 1 ? 'hour' : 'hours'} ago';
    }
    if (diff.inDays < 30) {
      final d = diff.inDays;
      return 'Last seen $d ${d == 1 ? 'day' : 'days'} ago';
    }
    if (diff.inDays < 365) {
      final mo = (diff.inDays / 30).floor().clamp(1, 11);
      return 'Last seen $mo ${mo == 1 ? 'month' : 'months'} ago';
    }
    final y = (diff.inDays / 365).floor().clamp(1, 99);
    return 'Last seen $y ${y == 1 ? 'year' : 'years'} ago';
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
    final resetScheduledAt = state.account['data_reset_scheduled_at'] as int?;
    final deletionScheduledAt = state.account['deletion_scheduled_at'] as int?;
    final quota =
        (state.account['profile_quota'] as int?) ?? (hasPrimary ? 3 : 1);

    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Flexiyo Accounts',
        fallbackRoute: '/settings',
      ),
      body: state.isLoading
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
                          padding:
                              EdgeInsets.symmetric(horizontal: 16, vertical: 6),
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
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ManageEmailsScreen(),
                          ),
                        ),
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
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ManageProfilesScreen(),
                          ),
                        ),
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
                                                : () =>
                                                    _saveDetails(primaryEmail),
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
                        subtitle: const Text('Requires 5 minute numeric OTP'),
                        trailing: TextButton(
                          onPressed: state.isBusy ? null : _requestPasswordOtp,
                          child: const Text('Send OTP'),
                        ),
                      ),
                      if (_showPasswordResetBox)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _passwordOtpSecondsLeft > 0
                                    ? 'OTP expires in ${_passwordOtpSecondsLeft ~/ 60}:${(_passwordOtpSecondsLeft % 60).toString().padLeft(2, '0')}'
                                    : 'OTP expired',
                                style: TextStyle(
                                  color: _passwordOtpSecondsLeft > 0
                                      ? cs.primary
                                      : cs.error,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: _passwordOtpCtrl,
                                keyboardType: TextInputType.number,
                                maxLength: 6,
                                decoration: const InputDecoration(
                                  labelText: '6 digit OTP',
                                  counterText: '',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: _newPasswordCtrl,
                                obscureText: _obscureNewPassword,
                                decoration: InputDecoration(
                                  labelText: 'New Password (min 8 chars)',
                                  border: const OutlineInputBorder(),
                                  suffixIcon: IconButton(
                                    onPressed: () => setState(
                                      () => _obscureNewPassword =
                                          !_obscureNewPassword,
                                    ),
                                    icon: HugeIcon(
                                      icon: _obscureNewPassword
                                          ? HugeIcons.strokeRoundedView
                                          : HugeIcons.strokeRoundedViewOffSlash,
                                      size: 20,
                                    ),
                                    tooltip: _obscureNewPassword
                                        ? 'Show password'
                                        : 'Hide password',
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: FilledButton(
                                  onPressed: state.isBusy ||
                                          _passwordOtpSecondsLeft == 0
                                      ? null
                                      : _changePassword,
                                  child: const Text('Update Password'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ListTile(
                        leading: const HugeIcon(
                            icon: HugeIcons.strokeRoundedDownload01),
                        title: const Text('Download My Data'),
                        subtitle: const Text(
                            'Export account, profiles, graph & local messages'),
                        onTap: state.isBusy ? null : _downloadMyData,
                      ),
                      ListTile(
                        leading: const HugeIcon(
                            icon: HugeIcons.strokeRoundedArchive),
                        title: const Text('Download & Reset Account'),
                        subtitle: const Text(
                            'Export snapshot ZIP or schedule 48h reset'),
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
                          subtitle: const Text(
                              'Open an offline read only export archive'),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant,
                          ),
                          onTap: () => context.push('/settings/time-machine'),
                        ),
                      if (resetScheduledAt != null)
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
                                  'Data reset scheduled (${_formatRemainingDays(resetScheduledAt)})',
                                ),
                              ),
                              TextButton(
                                onPressed: state.isBusy
                                    ? null
                                    : () => _toggleAccountReset(true),
                                child: const Text('Cancel Reset'),
                              ),
                            ],
                          ),
                        )
                      else
                        ListTile(
                          leading: HugeIcon(
                            icon: HugeIcons.strokeRoundedRefresh,
                            color: cs.error,
                          ),
                          title: Text(
                            'Reset Account Data',
                            style: TextStyle(color: cs.error),
                          ),
                          subtitle:
                              const Text('15 day grace period before purge'),
                          onTap: state.isBusy
                              ? null
                              : () => _toggleAccountReset(false),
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
                          subtitle: const Text(
                              '30 day grace period before permanent deletion'),
                          onTap: state.isBusy
                              ? null
                              : () => _toggleAccountDeletion(false),
                        ),
                      const SizedBox(height: 8),
                      _buildSectionHeader(context, "Where You're Logged In"),
                      Card(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 4),
                        child: state.sessions.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(16),
                                child: Text('No active sessions'),
                              )
                            : Column(
                                children: [
                                  for (var i = 0;
                                      i < state.sessions.length;
                                      i++) ...[
                                    if (i > 0) const Divider(height: 1),
                                    Builder(
                                      builder: (context) {
                                        final s = state.sessions[i];
                                        final isCurrent =
                                            s['is_current'] == true;
                                        final id = s['id'] as int;
                                        final lastSeen =
                                            (s['last_seen_at'] as int?) ??
                                                (s['created_at'] as int?);
                                        return ListTile(
                                          leading: const HugeIcon(
                                            icon: HugeIcons
                                                .strokeRoundedSmartPhone01,
                                          ),
                                          title: Text(
                                            isCurrent
                                                ? 'This device'
                                                : 'Other device',
                                          ),
                                          subtitle: Text(
                                            isCurrent
                                                ? 'Last seen just now'
                                                : _formatLastSeen(lastSeen),
                                          ),
                                          trailing: isCurrent
                                              ? const Chip(
                                                  label: Text('Current'),
                                                )
                                              : TextButton(
                                                  onPressed: state.isBusy
                                                      ? null
                                                      : () => ref
                                                          .read(accountsProvider
                                                              .notifier)
                                                          .revokeSession(id),
                                                  child: const Text('Revoke'),
                                                ),
                                        );
                                      },
                                    ),
                                  ],
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
    );
  }
}
