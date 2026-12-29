import 'package:flexiyo/providers/accounts_provider.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:material_ui/material_ui.dart';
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
  bool _changingRecovery = false;
  bool _primaryOtpSent = false;
  bool _recoveryOtpSent = false;
  String _primaryOtpText = '';
  String _recoveryOtpText = '';

  @override
  void initState() {
    super.initState();
    _primaryOtpCtrl.addListener(() {
      if (mounted) {
        setState(() => _primaryOtpText = _primaryOtpCtrl.text.trim());
      }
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
          _changingRecovery = false;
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

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountsProvider);
    _syncFromAccount(state.account);

    final savedPrimary = ((state.account['email'] as String?) ?? '').trim();
    final savedRecovery =
        ((state.account['recovery_email'] as String?) ?? '').trim();

    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Manage Emails',
        fallbackRoute: '/settings/accounts',
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          _EmailSectionCard(
            sectionLabel: 'PRIMARY EMAIL',
            addTitle: 'Add Primary Email',
            changeTitle: 'Change Primary Email',
            description:
                'Verification is required before saving. A verified primary email unlocks up to 3 profiles and password recovery.',
            savedEmail: savedPrimary,
            isChanging: _changingPrimary,
            otpSent: _primaryOtpSent,
            isBusy: state.isBusy,
            emailController: _primaryEmailCtrl,
            otpController: _primaryOtpCtrl,
            otpLength: _primaryOtpText.length,
            onEmailChanged: () => setState(() {}),
            onStartChange: () => setState(() {
              _changingPrimary = true;
              _primaryOtpSent = false;
              _primaryOtpCtrl.clear();
            }),
            onCancelChange: () => setState(() {
              _changingPrimary = false;
              _primaryOtpSent = false;
              _primaryOtpCtrl.clear();
              _primaryEmailCtrl.text = savedPrimary;
            }),
            onRequestOtp: () => _requestOtp('primary'),
            onConfirmOtp: () => _confirmOtp('primary'),
          ),
          const SizedBox(height: 20),
          _EmailSectionCard(
            sectionLabel: 'RECOVERY EMAIL',
            addTitle: 'Add Recovery Email',
            changeTitle: 'Change Recovery Email',
            description:
                'Verification is required before saving. Used to recover your Flexiyo Account if you lose access to your primary email.',
            savedEmail: savedRecovery,
            isChanging: _changingRecovery,
            otpSent: _recoveryOtpSent,
            isBusy: state.isBusy,
            emailController: _recoveryEmailCtrl,
            otpController: _recoveryOtpCtrl,
            otpLength: _recoveryOtpText.length,
            onEmailChanged: () => setState(() {}),
            onStartChange: () => setState(() {
              _changingRecovery = true;
              _recoveryOtpSent = false;
              _recoveryOtpCtrl.clear();
            }),
            onCancelChange: () => setState(() {
              _changingRecovery = false;
              _recoveryOtpSent = false;
              _recoveryOtpCtrl.clear();
              _recoveryEmailCtrl.text = savedRecovery;
            }),
            onRequestOtp: () => _requestOtp('recovery'),
            onConfirmOtp: () => _confirmOtp('recovery'),
          ),
        ],
      ),
    );
  }
}

class _EmailSectionCard extends StatelessWidget {
  const _EmailSectionCard({
    required this.sectionLabel,
    required this.addTitle,
    required this.changeTitle,
    required this.description,
    required this.savedEmail,
    required this.isChanging,
    required this.otpSent,
    required this.isBusy,
    required this.emailController,
    required this.otpController,
    required this.otpLength,
    required this.onEmailChanged,
    required this.onStartChange,
    required this.onCancelChange,
    required this.onRequestOtp,
    required this.onConfirmOtp,
  });

  final String sectionLabel;
  final String addTitle;
  final String changeTitle;
  final String description;
  final String savedEmail;
  final bool isChanging;
  final bool otpSent;
  final bool isBusy;
  final TextEditingController emailController;
  final TextEditingController otpController;
  final int otpLength;
  final VoidCallback onEmailChanged;
  final VoidCallback onStartChange;
  final VoidCallback onCancelChange;
  final VoidCallback onRequestOtp;
  final VoidCallback onConfirmOtp;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasSaved = savedEmail.isNotEmpty;
    final trimmedInput = emailController.text.trim();
    final canSendCode = !isBusy &&
        trimmedInput.isNotEmpty &&
        trimmedInput.toLowerCase() != savedEmail.toLowerCase();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          sectionLabel,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: cs.primary,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
              ),
        ),
        const SizedBox(height: 8),
        if (!hasSaved || isChanging)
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
                          hasSaved ? changeTitle : addTitle,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (hasSaved)
                        TextButton(
                          onPressed: isBusy ? null : onCancelChange,
                          child: const Text('Cancel'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                    onChanged: (_) => onEmailChanged(),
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
                        onPressed: canSendCode ? onRequestOtp : null,
                        child: Text(otpSent ? 'Resend Code' : 'Send Code'),
                      ),
                    ],
                  ),
                  if (otpSent) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: otpController,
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
                              isBusy || otpLength != 6 ? null : onConfirmOtp,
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
                          savedEmail,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.green.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          'Verified',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.green.shade700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      FilledButton.tonal(
                        onPressed: isBusy ? null : onStartChange,
                        child: const Text('Change Email'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
