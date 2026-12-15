import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/widgets/auth/auth_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';

class EmailVerificationForm extends ConsumerStatefulWidget {
  const EmailVerificationForm({
    super.key,
    required this.username,
    required this.onVerified,
    this.onSkip,
    this.initialEmail,
    this.isEmailVerified = false,
    this.showSkip = false,
  });

  final String username;
  final VoidCallback onVerified;
  final VoidCallback? onSkip;
  final String? initialEmail;
  final bool isEmailVerified;
  final bool showSkip;

  @override
  ConsumerState<EmailVerificationForm> createState() =>
      _EmailVerificationFormState();
}

class _EmailVerificationFormState extends ConsumerState<EmailVerificationForm> {
  late final TextEditingController _emailController =
      TextEditingController(text: widget.initialEmail ?? '');
  final _codeController = TextEditingController();

  bool _isSavingEmail = false;
  bool _isVerifyingEmail = false;
  bool _emailCodeSent = false;
  String? _emailError;
  String? _emailSuccess;

  @override
  void initState() {
    super.initState();
    _emailController.addListener(_onEmailEdited);
  }

  void _onEmailEdited() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _emailController.removeListener(_onEmailEdited);
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  String _formatError(Object e) {
    if (e is FlexiyoException) return e.message;
    return e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
  }

  Future<void> _handleSaveEmail() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@') || !email.contains('.')) {
      setState(() => _emailError = 'Please enter a valid email address.');
      return;
    }

    setState(() {
      _isSavingEmail = true;
      _emailError = null;
      _emailSuccess = null;
    });

    try {
      await ref.read(authProvider.notifier).updateEmail(email);
      if (!mounted) return;
      setState(() {
        _isSavingEmail = false;
        _emailCodeSent = true;
        _emailSuccess = 'Verification code sent to $email';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSavingEmail = false;
        _emailError = _formatError(e);
      });
    }
  }

  Future<void> _handleVerifyCode() async {
    final code = _codeController.text.trim();
    if (code.isEmpty || code.length < 6) {
      setState(() => _emailError = 'Please enter the verification code.');
      return;
    }

    setState(() {
      _isVerifyingEmail = true;
      _emailError = null;
    });

    try {
      await ref.read(authProvider.notifier).verifyEmail(code);
      if (!mounted) return;
      widget.onVerified();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isVerifyingEmail = false;
        _emailError = _formatError(e);
      });
    }
  }

  Widget _buildBenefitRow({
    required dynamic icon,
    required Color iconColor,
    required String title,
    required String desc,
    required bool isDark,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HugeIcon(icon: icon, color: iconColor, size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF18181B),
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                desc,
                style: TextStyle(
                  color: isDark ? Colors.white70 : Colors.black54,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currentEmail = widget.initialEmail?.trim() ?? '';
    final hasEmail = currentEmail.isNotEmpty;
    final isVerified = hasEmail && widget.isEmailVerified;

    final String heading;
    final String cardTitle;
    final String buttonLabel;
    if (isVerified) {
      heading = 'Change Your Email';
      cardTitle = 'What happens when you change your email?';
      buttonLabel = 'Change Email';
    } else if (hasEmail) {
      heading = 'Verify Your Email';
      cardTitle = 'Why verify an email?';
      buttonLabel = 'Verify Email';
    } else {
      heading = 'Add Your Email';
      cardTitle = 'Why add an email?';
      buttonLabel = 'Add Email';
    }

    final inputMatchesCurrent = isVerified &&
        _emailController.text.trim().toLowerCase() ==
            currentEmail.toLowerCase();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          heading,
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.5,
            color: isDark ? Colors.white : const Color(0xFF18181B),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Verify your email to unlock various features, multiple profiles, account recovery and many more.',
          style: TextStyle(
            fontSize: 14,
            height: 1.4,
            color: isDark ? Colors.white70 : Colors.black87,
          ),
        ),
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? AppTheme.bgDarkSurface : const Color(0xFFF4F4F5),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? AppTheme.borderDefault : const Color(0xFFE4E4E7),
              width: 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                cardTitle,
                style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF18181B),
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 14),
              if (isVerified) ...[
                _buildBenefitRow(
                  icon: HugeIcons.strokeRoundedMailCheck,
                  iconColor: const Color(0xFF38BDF8),
                  title: 'Verification Required',
                  desc:
                      'Your new email must be confirmed with a 6-digit code before it replaces your current verified address.',
                  isDark: isDark,
                ),
                const SizedBox(height: 12),
                _buildBenefitRow(
                  icon: HugeIcons.strokeRoundedKey01,
                  iconColor: const Color(0xFF34D399),
                  title: 'Security & Recovery',
                  desc:
                      'Account recovery codes and new-login security alerts will be delivered to your updated email.',
                  isDark: isDark,
                ),
                const SizedBox(height: 12),
                _buildBenefitRow(
                  icon: HugeIcons.strokeRoundedShield01,
                  iconColor: const Color(0xFFF472B6),
                  title: 'Zero Spam Guarantee',
                  desc:
                      'No marketing, no tracking. Your email address is strictly used for verification and security alerts.',
                  isDark: isDark,
                ),
              ] else ...[
                _buildBenefitRow(
                  icon: HugeIcons.strokeRoundedKey01,
                  iconColor: const Color(0xFF38BDF8),
                  title: 'Account Recovery',
                  desc:
                      'Flexiyo is end-to-end encrypted. An email is the only way to recover your account if you forget your password.',
                  isDark: isDark,
                ),
                const SizedBox(height: 12),
                _buildBenefitRow(
                  icon: HugeIcons.strokeRoundedShield01,
                  iconColor: const Color(0xFF34D399),
                  title: 'Security Alerts',
                  desc:
                      'Receive immediate notifications if a new or unrecognized device signs into your account.',
                  isDark: isDark,
                ),
                const SizedBox(height: 12),
                _buildBenefitRow(
                  icon: HugeIcons.strokeRoundedMailCheck,
                  iconColor: const Color(0xFFF472B6),
                  title: 'Zero Spam Guarantee',
                  desc:
                      'No marketing, no tracking. Your email address is strictly used for critical security alerts.',
                  isDark: isDark,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (!_emailCodeSent) ...[
          AuthTextField(
            label: 'Email address',
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (!inputMatchesCurrent && !_isSavingEmail) _handleSaveEmail();
            },
          ),
          if (_emailError != null) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                _emailError!,
                style: const TextStyle(
                  color: Color(0xFFED4956),
                  fontSize: 13,
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: (_isSavingEmail || inputMatchesCurrent)
                  ? null
                  : _handleSaveEmail,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                disabledBackgroundColor:
                    AppTheme.primary.withValues(alpha: 0.5),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              child: _isSavingEmail
                  ? const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.0,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(width: 10),
                        Text(
                          'Sending code…',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    )
                  : Text(
                      buttonLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
            ),
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF132A1C) : const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFF22C55E)
                    .withValues(alpha: isDark ? 0.4 : 0.6),
              ),
            ),
            child: Row(
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                  color: Color(0xFF22C55E),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _emailSuccess ?? 'Verification code sent.',
                    style: const TextStyle(
                      color: Color(0xFF22C55E),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          AuthTextField(
            label: '6-digit verification code',
            controller: _codeController,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _handleVerifyCode(),
          ),
          if (_emailError != null) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                _emailError!,
                style: const TextStyle(
                  color: Color(0xFFED4956),
                  fontSize: 13,
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: _isVerifyingEmail ? null : _handleVerifyCode,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                disabledBackgroundColor:
                    AppTheme.primary.withValues(alpha: 0.5),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              child: _isVerifyingEmail
                  ? const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.0,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(width: 10),
                        Text(
                          'Verifying…',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    )
                  : const Text(
                      'Verify & Continue',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => setState(() {
              _emailCodeSent = false;
              _emailError = null;
            }),
            child: const Text('Change email address'),
          ),
        ],
        if (widget.showSkip && widget.onSkip != null) ...[
          const SizedBox(height: 14),
          SizedBox(
            height: 46,
            child: TextButton(
              onPressed: widget.onSkip,
              style: TextButton.styleFrom(
                foregroundColor: isDark ? Colors.white70 : Colors.black87,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              child: const Text(
                'Skip for now',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Center(
          child: Text(
            'Account @${widget.username}',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white38 : Colors.black38,
            ),
          ),
        ),
      ],
    );
  }
}
