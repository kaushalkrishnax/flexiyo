import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flexiyo/providers/accounts_provider.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:flexiyo/widgets/settings/accounts_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
  final _primaryEmailCtrl = TextEditingController();
  final _primaryOtpCtrl = TextEditingController();
  final _recoveryEmailCtrl = TextEditingController();
  final _recoveryOtpCtrl = TextEditingController();
  final _passwordOtpCtrl = TextEditingController();
  final _newPasswordCtrl = TextEditingController();

  String? _dob;
  bool _syncedControllers = false;
  bool _showPrimaryOtpInput = false;
  bool _showRecoveryOtpInput = false;
  bool _showPasswordResetBox = false;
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
    _primaryEmailCtrl.dispose();
    _primaryOtpCtrl.dispose();
    _recoveryEmailCtrl.dispose();
    _recoveryOtpCtrl.dispose();
    _passwordOtpCtrl.dispose();
    _newPasswordCtrl.dispose();
    super.dispose();
  }

  void _syncFromState(Map<String, dynamic> account) {
    if (_syncedControllers || account.isEmpty) return;
    _syncedControllers = true;
    _accountNameCtrl.text = (account['account_name'] as String?) ?? '';
    _primaryEmailCtrl.text = (account['email'] as String?) ?? '';
    _recoveryEmailCtrl.text = (account['recovery_email'] as String?) ?? '';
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

  Future<void> _saveDetails() async {
    try {
      await ref.read(accountsProvider.notifier).saveDetails(
            accountName: _accountNameCtrl.text.trim(),
            dob: _dob ?? '',
            email: _primaryEmailCtrl.text.trim(),
          );
      _syncedControllers = false;
      _showSnack('Account details saved');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _pickDob() async {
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
  }

  Future<void> _requestEmailOtp(String target) async {
    try {
      final email = target == 'primary'
          ? _primaryEmailCtrl.text.trim()
          : _recoveryEmailCtrl.text.trim();
      await ref.read(accountsProvider.notifier).requestEmailOtp(
            target: target,
            email: email.isEmpty ? null : email,
          );
      if (!mounted) return;
      setState(() {
        if (target == 'primary') {
          _showPrimaryOtpInput = true;
        } else {
          _showRecoveryOtpInput = true;
        }
      });
      _showSnack('6 digit verification code sent');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _confirmEmailOtp(String target) async {
    final code = target == 'primary'
        ? _primaryOtpCtrl.text.trim()
        : _recoveryOtpCtrl.text.trim();
    if (code.length != 6) {
      _showSnack('Enter the 6 digit code', isError: true);
      return;
    }
    try {
      await ref
          .read(accountsProvider.notifier)
          .confirmEmailOtp(target: target, code: code);
      if (target == 'primary') {
        _primaryOtpCtrl.clear();
        _showPrimaryOtpInput = false;
      } else {
        _recoveryOtpCtrl.clear();
        _showRecoveryOtpInput = false;
      }
      _syncedControllers = false;
      _showSnack('Email verified');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _saveRecoveryEmail() async {
    try {
      await ref
          .read(accountsProvider.notifier)
          .saveRecoveryEmail(_recoveryEmailCtrl.text.trim());
      _syncedControllers = false;
      _showSnack('Recovery email updated');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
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
    try {
      await ref.read(accountsProvider.notifier).changePassword(
            otp: _passwordOtpCtrl.text.trim(),
            newPassword: _newPasswordCtrl.text,
          );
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
      await file.writeAsString(
          const JsonEncoder.withIndent('  ').convert(combined));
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

  Future<void> _createNewProfileDialog() async {
    final usernameCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create Profile'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: usernameCtrl,
              decoration: const InputDecoration(
                labelText: 'Username',
                prefixText: '@',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Display name'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Create'),
          ),
        ],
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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Transfer @$username'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Enter the verified primary email of the destination Flexiyo Account and your current password.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: emailCtrl,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Destination email'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: passCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Your password'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Transfer'),
          ),
        ],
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

  String _formatRemainingDays(int? epochSeconds) {
    if (epochSeconds == null) return '';
    final diff = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000)
        .difference(DateTime.now());
    final days = diff.inDays.clamp(0, 999);
    if (days > 0) return '$days day${days == 1 ? '' : 's'} remaining';
    final hours = diff.inHours.clamp(0, 24);
    return '$hours hour${hours == 1 ? '' : 's'} remaining';
  }

  Widget _buildStatusBadge(BuildContext context, bool verified) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: verified
            ? Colors.green.withValues(alpha: 0.14)
            : cs.errorContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        verified ? 'Verified' : 'Unverified',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: verified ? Colors.green.shade700 : cs.error,
        ),
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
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

    final activeProfileId = ref.watch(authProvider).activeProfile?.id;
    final primaryVerified = state.account['primary_email_verified'] == true;
    final recoveryVerified = state.account['recovery_email_verified'] == true;
    final resetScheduledAt = state.account['data_reset_scheduled_at'] as int?;
    final deletionScheduledAt = state.account['deletion_scheduled_at'] as int?;
    final quota =
        (state.account['profile_quota'] as int?) ?? (primaryVerified ? 3 : 1);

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
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextField(
                              controller: _accountNameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Account Name',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 12),
                            InkWell(
                              onTap: _pickDob,
                              child: InputDecorator(
                                decoration: const InputDecoration(
                                  labelText: 'Date of Birth',
                                  border: OutlineInputBorder(),
                                  suffixIcon:
                                      Icon(Icons.calendar_today_rounded, size: 18),
                                ),
                                child: Text(_dob ?? 'Select date'),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _primaryEmailCtrl,
                              keyboardType: TextInputType.emailAddress,
                              decoration: InputDecoration(
                                labelText: 'Primary Email',
                                border: const OutlineInputBorder(),
                                suffix:
                                    _buildStatusBadge(context, primaryVerified),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                FilledButton.tonal(
                                  onPressed: state.isBusy ? null : _saveDetails,
                                  child: const Text('Save Details'),
                                ),
                                const SizedBox(width: 8),
                                if (!primaryVerified)
                                  OutlinedButton(
                                    onPressed: state.isBusy
                                        ? null
                                        : () => _requestEmailOtp('primary'),
                                    child: const Text('Verify Email'),
                                  ),
                              ],
                            ),
                            if (_showPrimaryOtpInput) ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _primaryOtpCtrl,
                                      keyboardType: TextInputType.number,
                                      maxLength: 6,
                                      decoration: const InputDecoration(
                                        labelText: '6 digit OTP',
                                        counterText: '',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton(
                                    onPressed: state.isBusy
                                        ? null
                                        : () => _confirmEmailOtp('primary'),
                                    child: const Text('Confirm'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const Divider(height: 32),
                      _buildSectionHeader(context, 'Privacy & Security'),
                      ListTile(
                        leading: const HugeIcon(
                            icon: HugeIcons.strokeRoundedLockPassword),
                        title: const Text('Change / Reset Password'),
                        subtitle: const Text('Requires 5 minute numeric OTP'),
                        trailing: TextButton(
                          onPressed:
                              state.isBusy ? null : _requestPasswordOtp,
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
                                obscureText: true,
                                decoration: const InputDecoration(
                                  labelText: 'New Password (min 8 chars)',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 8),
                              FilledButton(
                                onPressed:
                                    state.isBusy || _passwordOtpSecondsLeft == 0
                                        ? null
                                        : _changePassword,
                                child: const Text('Update Password'),
                              ),
                            ],
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextField(
                              controller: _recoveryEmailCtrl,
                              keyboardType: TextInputType.emailAddress,
                              decoration: InputDecoration(
                                labelText: 'Recovery Email (optional)',
                                border: const OutlineInputBorder(),
                                suffix: _recoveryEmailCtrl.text.trim().isNotEmpty
                                    ? _buildStatusBadge(
                                        context, recoveryVerified)
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                FilledButton.tonal(
                                  onPressed:
                                      state.isBusy ? null : _saveRecoveryEmail,
                                  child: const Text('Save Recovery'),
                                ),
                                const SizedBox(width: 8),
                                if (_recoveryEmailCtrl.text.trim().isNotEmpty &&
                                    !recoveryVerified)
                                  OutlinedButton(
                                    onPressed: state.isBusy
                                        ? null
                                        : () => _requestEmailOtp('recovery'),
                                    child: const Text('Verify'),
                                  ),
                              ],
                            ),
                            if (_showRecoveryOtpInput) ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _recoveryOtpCtrl,
                                      keyboardType: TextInputType.number,
                                      maxLength: 6,
                                      decoration: const InputDecoration(
                                        labelText: 'Recovery 6 digit OTP',
                                        counterText: '',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton(
                                    onPressed: state.isBusy
                                        ? null
                                        : () => _confirmEmailOtp('recovery'),
                                    child: const Text('Confirm'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Text(
                          "Where You're Logged In",
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      ...state.sessions.map((s) {
                        final isCurrent = s['is_current'] == true;
                        final id = s['id'] as int;
                        final installId =
                            (s['installation_id'] as String?) ?? 'Device';
                        return ListTile(
                          leading: const HugeIcon(
                              icon: HugeIcons.strokeRoundedSmartPhone01),
                          title: Text(isCurrent ? 'This device' : 'Session #$id'),
                          subtitle: Text(installId),
                          trailing: isCurrent
                              ? const Chip(label: Text('Current'))
                              : TextButton(
                                  onPressed: state.isBusy
                                      ? null
                                      : () => ref
                                          .read(accountsProvider.notifier)
                                          .revokeSession(id),
                                  child: const Text('Revoke'),
                                ),
                        );
                      }),
                      ListTile(
                        leading: const HugeIcon(
                            icon: HugeIcons.strokeRoundedDownload01),
                        title: const Text('Download My Data'),
                        subtitle: const Text(
                            'Export account, profiles, graph & local messages'),
                        onTap: state.isBusy ? null : _downloadMyData,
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
                      const Divider(height: 32),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'MANAGE PROFILES (${state.profiles.length} of $quota)',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelMedium
                                    ?.copyWith(
                                      color: cs.primary,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.8,
                                    ),
                              ),
                            ),
                            if (state.profiles.length < quota)
                              FilledButton.tonalIcon(
                                onPressed: state.isBusy
                                    ? null
                                    : _createNewProfileDialog,
                                icon: const Icon(Icons.add, size: 18),
                                label: const Text('New Profile'),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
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
                          if (isMounted) 'Mounted',
                          if (deactivatedAt != null) 'Deactivated',
                          if (profileDelAt != null)
                            'Deleting (${_formatRemainingDays(profileDelAt)})',
                        ];

                        return Card(
                          margin: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 5),
                          child: ListTile(
                            leading: CachedAvatar(
                              url: avatarUrl,
                              size: 42,
                              fallbackText: username,
                            ),
                            title: Text(
                              '@$username',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              statusParts.isEmpty
                                  ? 'Ready'
                                  : statusParts.join(' • '),
                            ),
                            trailing: PopupMenuButton<String>(
                              onSelected: (action) async {
                                if (action == 'transfer') {
                                  await _transferProfileDialog(id, username);
                                  return;
                                }
                                try {
                                  await ref
                                      .read(accountsProvider.notifier)
                                      .runProfileAction(id, action);
                                  if (action == 'switch') {
                                    _showSnack('Switched to @$username');
                                  }
                                } catch (e) {
                                  _showSnack(e.toString(), isError: true);
                                }
                              },
                              itemBuilder: (_) => [
                                if (!isActive)
                                  const PopupMenuItem(
                                    value: 'switch',
                                    child: Text('Switch to profile'),
                                  ),
                                PopupMenuItem(
                                  value: isMounted ? 'unmount' : 'mount',
                                  child: Text(
                                    isMounted
                                        ? 'Unmount from this device'
                                        : 'Mount on this device',
                                  ),
                                ),
                                PopupMenuItem(
                                  value: deactivatedAt != null
                                      ? 'reactivate'
                                      : 'deactivate',
                                  child: Text(
                                    deactivatedAt != null
                                        ? 'Reactivate profile'
                                        : 'Deactivate profile',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'transfer',
                                  child: Text('Transfer ownership'),
                                ),
                                PopupMenuItem(
                                  value: profileDelAt != null
                                      ? 'cancel_delete'
                                      : 'schedule_delete',
                                  child: Text(
                                    profileDelAt != null
                                        ? 'Cancel scheduled deletion'
                                        : 'Schedule 30 day deletion',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
    );
  }
}
