import 'package:flexiyo/providers/accounts_provider.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';

class ManageEmailsScreen extends ConsumerStatefulWidget {
  const ManageEmailsScreen({super.key});

  @override
  ConsumerState<ManageEmailsScreen> createState() => _ManageEmailsScreenState();
}

class _ManageEmailsScreenState extends ConsumerState<ManageEmailsScreen> {
  final _primaryEmailCtrl = TextEditingController();
  final _primaryOtpCtrl = TextEditingController();
  final _recoveryEmailCtrl = TextEditingController();
  final _recoveryOtpCtrl = TextEditingController();

  bool _synced = false;
  bool _changingPrimary = false;
  bool _primaryOtpSent = false;
  bool _recoveryOtpSent = false;
  String _primaryOtpText = '';
  String _recoveryOtpText = '';

  @override
  void initState() {
    super.initState();
    _primaryOtpCtrl.addListener(() {
      if (mounted) setState(() => _primaryOtpText = _primaryOtpCtrl.text.trim());
    });
    _recoveryOtpCtrl.addListener(() {
      if (mounted) {
        setState(() => _recoveryOtpText = _recoveryOtpCtrl.text.trim());
      }
    });
  }

  @override
  void dispose() {
    _primaryEmailCtrl.dispose();
    _primaryOtpCtrl.dispose();
    _recoveryEmailCtrl.dispose();
    _recoveryOtpCtrl.dispose();
    super.dispose();
  }

  void _syncFromAccount(Map<String, dynamic> account) {
    if (_synced || account.isEmpty) return;
    _synced = true;
    _primaryEmailCtrl.text = (account['email'] as String?) ?? '';
    _recoveryEmailCtrl.text = (account['recovery_email'] as String?) ?? '';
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

  Future<void> _requestOtp(String target) async {
    final email = target == 'primary'
        ? _primaryEmailCtrl.text.trim()
        : _recoveryEmailCtrl.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      _showSnack('Enter a valid email address', isError: true);
      return;
    }
    try {
      await ref.read(accountsProvider.notifier).requestEmailOtp(
            target: target,
            email: email,
          );
      if (!mounted) return;
      setState(() {
        if (target == 'primary') {
          _primaryOtpSent = true;
        } else {
          _recoveryOtpSent = true;
        }
      });
      _showSnack('6 digit verification code sent to $email');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _confirmOtp(String target) async {
    final code = target == 'primary' ? _primaryOtpText : _recoveryOtpText;
    if (code.length != 6) {
      _showSnack('Enter the 6 digit code', isError: true);
      return;
    }
    try {
      await ref
          .read(accountsProvider.notifier)
          .confirmEmailOtp(target: target, code: code);
      await ref.read(authProvider.notifier).bootstrap();
      if (!mounted) return;
      setState(() {
        if (target == 'primary') {
          _primaryOtpCtrl.clear();
          _primaryOtpSent = false;
          _changingPrimary = false;
        } else {
          _recoveryOtpCtrl.clear();
          _recoveryOtpSent = false;
        }
        _synced = false;
      });
      _showSnack(
        target == 'primary'
            ? 'Primary email verified and saved'
            : 'Recovery email verified and saved',
      );
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _saveRecoveryEmail() async {
    try {
      await ref
          .read(accountsProvider.notifier)
          .saveRecoveryEmail(_recoveryEmailCtrl.text.trim());
      if (!mounted) return;
      setState(() {
        _recoveryOtpSent = false;
        _synced = false;
      });
      _showSnack('Recovery email saved');
    } catch (e) {
      _showSnack(e.toString(), isError: true);
    }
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final state = ref.watch(accountsProvider);
    _syncFromAccount(state.account);

    final savedPrimary = ((state.account['email'] as String?) ?? '').trim();
    final hasPrimary = savedPrimary.isNotEmpty;
    final savedRecovery =
        ((state.account['recovery_email'] as String?) ?? '').trim();
    final recoveryVerified = state.account['recovery_email_verified'] == true;

    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Manage Emails',
        fallbackRoute: '/settings/accounts',
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          Text(
            'PRIMARY EMAIL',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
          ),
          const SizedBox(height: 8),
          if (!hasPrimary || _changingPrimary)
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        HugeIcon(
                          icon: HugeIcons.strokeRoundedMail01,
                          size: 22,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            hasPrimary
                                ? 'Change Primary Email'
                                : 'Add Primary Email',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (hasPrimary)
                          TextButton(
                            onPressed: state.isBusy
                                ? null
                                : () => setState(() {
                                      _changingPrimary = false;
                                      _primaryOtpSent = false;
                                      _primaryOtpCtrl.clear();
                                      _primaryEmailCtrl.text = savedPrimary;
                                    }),
                            child: const Text('Cancel'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Verification is required before saving. A verified primary email unlocks up to 3 profiles and password recovery.',
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _primaryEmailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Email address',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        FilledButton.tonal(
                          onPressed: state.isBusy ||
                                  _primaryEmailCtrl.text.trim().isEmpty ||
                                  _primaryEmailCtrl.text.trim().toLowerCase() ==
                                      savedPrimary.toLowerCase()
                              ? null
                              : () => _requestOtp('primary'),
                          child: Text(
                            _primaryOtpSent ? 'Resend Code' : 'Send Code',
                          ),
                        ),
                      ],
                    ),
                    if (_primaryOtpSent) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _primaryOtpCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        decoration: const InputDecoration(
                          labelText: '6 digit verification code',
                          counterText: '',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          FilledButton(
                            onPressed:
                                state.isBusy || _primaryOtpText.length != 6
                                    ? null
                                    : () => _confirmOtp('primary'),
                            child: const Text('Verify & Save'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            )
          else
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        HugeIcon(
                          icon: HugeIcons.strokeRoundedMail01,
                          size: 22,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            savedPrimary,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        _buildStatusBadge(context, true),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        FilledButton.tonal(
                          onPressed: state.isBusy
                              ? null
                              : () => setState(() {
                                    _changingPrimary = true;
                                    _primaryOtpSent = false;
                                    _primaryOtpCtrl.clear();
                                  }),
                          child: const Text('Change Email'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 24),
          Text(
            'RECOVERY EMAIL',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
          ),
          const SizedBox(height: 8),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Used to recover your Flexiyo Account if you lose access to your primary email.',
                    style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _recoveryEmailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Recovery Email (optional)',
                      border: const OutlineInputBorder(),
                      suffix: savedRecovery.isNotEmpty
                          ? _buildStatusBadge(context, recoveryVerified)
                          : null,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (_recoveryEmailCtrl.text.trim().isNotEmpty &&
                          (!recoveryVerified ||
                              _recoveryEmailCtrl.text.trim().toLowerCase() !=
                                  savedRecovery.toLowerCase()))
                        OutlinedButton(
                          onPressed: state.isBusy
                              ? null
                              : () => _requestOtp('recovery'),
                          child: Text(_recoveryOtpSent ? 'Resend' : 'Verify'),
                        ),
                      if (_recoveryEmailCtrl.text.trim().isNotEmpty &&
                          (!recoveryVerified ||
                              _recoveryEmailCtrl.text.trim().toLowerCase() !=
                                  savedRecovery.toLowerCase()))
                        const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: state.isBusy ? null : _saveRecoveryEmail,
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                  if (_recoveryOtpSent) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _recoveryOtpCtrl,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                        labelText: 'Recovery 6 digit code',
                        counterText: '',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        FilledButton(
                          onPressed:
                              state.isBusy || _recoveryOtpText.length != 6
                                  ? null
                                  : () => _confirmOtp('recovery'),
                          child: const Text('Confirm'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
