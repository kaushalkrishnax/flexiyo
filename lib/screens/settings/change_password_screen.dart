import 'dart:async';

import 'package:flexiyo/core/layout/breakpoints.dart';
import 'package:flexiyo/core/screen_security.dart';
import 'package:flexiyo/providers/accounts_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/auth/password_visibility_toggle.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({
    super.key,
    this.isForgotFlow = false,
  });

  final bool isForgotFlow;

  @override
  ConsumerState<ChangePasswordScreen> createState() =>
      _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _currentCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _submitting = false;
  String? _emailVerificationProof;
  String? _error;

  bool get _hasProof =>
      _emailVerificationProof != null && _emailVerificationProof!.isNotEmpty;

  bool get _showCurrentField => !widget.isForgotFlow && !_hasProof;

  bool get _isFormValid {
    final newPw = _newCtrl.text;
    final confirmPw = _confirmCtrl.text;
    if (newPw.length < 8 || newPw != confirmPw) return false;
    if (_showCurrentField && _currentCtrl.text.isEmpty) return false;
    if (widget.isForgotFlow && !_hasProof) return false;
    return true;
  }

  @override
  void initState() {
    super.initState();
    unawaited(ScreenSecurity.setSecure(true));
    _currentCtrl.addListener(_onFieldChanged);
    _newCtrl.addListener(_onFieldChanged);
    _confirmCtrl.addListener(_onFieldChanged);
    if (widget.isForgotFlow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openVerifyEmailModal();
      });
    }
  }

  @override
  void dispose() {
    unawaited(ScreenSecurity.setSecure(false));
    _currentCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  void _onFieldChanged() {
    if (mounted) setState(() => _error = null);
  }

  Future<void> _openVerifyEmailModal() async {
    final api = ref.read(apiServiceProvider);
    final account = widget.isForgotFlow
        ? <String, dynamic>{}
        : ref.read(accountsProvider).account;
    final primaryEmail = (account['email'] as String?)?.trim() ?? '';
    final recoveryEmail = (account['recovery_email'] as String?)?.trim() ?? '';
    final recoveryVerified = account['recovery_email_verified'] == 1 ||
        account['recovery_email_verified'] == true;

    final options = <({String target, String label})>[
      if (primaryEmail.isNotEmpty) (target: 'primary', label: primaryEmail),
      if (recoveryVerified && recoveryEmail.isNotEmpty)
        (target: 'recovery', label: recoveryEmail),
    ];

    var selectedTarget = options.isNotEmpty ? options.first.target : 'primary';
    final identifierCtrl = TextEditingController();
    final otpCtrl = TextEditingController();
    final otpFocus = FocusNode();
    var otpSent = false;
    var busy = false;
    String? modalError;

    final proof = await showDialog<String>(
      context: context,
      barrierDismissible: !widget.isForgotFlow,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Dialog(
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440, minWidth: 320),
            child: AppPopup(
              title: 'Verify your email',
              showCloseButton: !widget.isForgotFlow,
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(null),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: busy || !otpSent
                      ? null
                      : () async {
                          setModalState(() {
                            busy = true;
                            modalError = null;
                          });
                          try {
                            final res = widget.isForgotFlow || options.isEmpty
                                ? await api.verifyForgotPasswordOtp(
                                    identifier: identifierCtrl.text.trim(),
                                    code: otpCtrl.text.trim(),
                                  )
                                : await api
                                    .verifyPasswordOtp(otpCtrl.text.trim());
                            final token =
                                res['emailVerificationProof'] as String? ?? '';
                            if (token.isEmpty) {
                              throw Exception('Verification failed');
                            }
                            if (ctx.mounted) Navigator.of(ctx).pop(token);
                          } catch (e) {
                            setModalState(() {
                              modalError =
                                  e.toString().replaceFirst('Exception: ', '');
                            });
                          } finally {
                            setModalState(() => busy = false);
                          }
                        },
                  child: const Text('Verify'),
                ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: widget.isForgotFlow || options.isEmpty
                              ? TextField(
                                  controller: identifierCtrl,
                                  enabled: !busy && !otpSent,
                                  keyboardType: TextInputType.emailAddress,
                                  decoration: const InputDecoration(
                                    labelText: 'Username or email',
                                    border: OutlineInputBorder(),
                                  ),
                                )
                              : DropdownButtonFormField<String>(
                                  initialValue: selectedTarget,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Email',
                                    border: OutlineInputBorder(),
                                  ),
                                  items: options
                                      .map(
                                        (opt) => DropdownMenuItem<String>(
                                          value: opt.target,
                                          child: Text(
                                            opt.label,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: busy
                                      ? null
                                      : (val) {
                                          if (val != null) {
                                            setModalState(
                                                () => selectedTarget = val);
                                          }
                                        },
                                ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: busy
                              ? null
                              : () async {
                                  setModalState(() {
                                    busy = true;
                                    modalError = null;
                                  });
                                  try {
                                    if (widget.isForgotFlow ||
                                        options.isEmpty) {
                                      final id = identifierCtrl.text.trim();
                                      if (id.isEmpty) {
                                        setModalState(() {
                                          busy = false;
                                          modalError =
                                              'Enter your username or email';
                                        });
                                        return;
                                      }
                                      await api.requestForgotPasswordOtp(
                                        identifier: id,
                                      );
                                    } else {
                                      await api.requestPasswordOtp(
                                        target: selectedTarget,
                                      );
                                    }
                                    setModalState(() => otpSent = true);
                                    WidgetsBinding.instance
                                        .addPostFrameCallback((_) {
                                      otpFocus.requestFocus();
                                    });
                                  } catch (e) {
                                    setModalState(() {
                                      modalError = e
                                          .toString()
                                          .replaceFirst('Exception: ', '');
                                    });
                                  } finally {
                                    setModalState(() => busy = false);
                                  }
                                },
                          child: Text(otpSent ? 'Resend' : 'Send OTP'),
                        ),
                      ],
                    ),
                    if (otpSent) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: otpCtrl,
                        focusNode: otpFocus,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        decoration: const InputDecoration(
                          labelText: '6 digit OTP',
                          counterText: '',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    if (modalError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        modalError!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    identifierCtrl.dispose();
    otpCtrl.dispose();
    otpFocus.dispose();

    if (proof != null && proof.isNotEmpty && mounted) {
      setState(() {
        _emailVerificationProof = proof;
        _currentCtrl.clear();
        _error = null;
      });
    } else if (widget.isForgotFlow && !_hasProof && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _submit() async {
    if (!_isFormValid || _submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final api = ref.read(apiServiceProvider);
      if (widget.isForgotFlow) {
        await api.changeForgotPasswordWithProof(
          emailVerificationProof: _emailVerificationProof!,
          newPassword: _newCtrl.text,
        );
      } else if (_hasProof) {
        await api.changePasswordWithProof(
          emailVerificationProof: _emailVerificationProof!,
          newPassword: _newCtrl.text,
        );
      } else {
        await api.changePasswordWithCurrent(
          currentPassword: _currentCtrl.text,
          newPassword: _newCtrl.text,
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password changed')),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mismatch =
        _confirmCtrl.text.isNotEmpty && _newCtrl.text != _confirmCtrl.text;

    return Scaffold(
      appBar: FlexiyoAppBar(
        title: widget.isForgotFlow ? 'Forgot Password' : 'Change Password',
        fallbackRoute: widget.isForgotFlow ? '/login' : '/settings/accounts',
      ),
      body: SafeArea(
        child: ResponsiveCenter(
          maxWidth: 720,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Set a new password for your account.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _currentCtrl,
                obscureText: _obscureCurrent,
                enabled: _showCurrentField && !_submitting,
                decoration: InputDecoration(
                  labelText: 'Current Password',
                  border: const OutlineInputBorder(),
                  suffixIcon: PasswordVisibilityToggle(
                    obscure: _obscureCurrent,
                    onPressed: () =>
                        setState(() => _obscureCurrent = !_obscureCurrent),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _showCurrentField && !_submitting
                      ? _openVerifyEmailModal
                      : null,
                  child: const Text('Forgotten password?'),
                ),
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _newCtrl,
                obscureText: _obscureNew,
                enabled: !_submitting,
                decoration: InputDecoration(
                  labelText: 'New Password',
                  helperText: 'Minimum 8 characters',
                  border: const OutlineInputBorder(),
                  suffixIcon: PasswordVisibilityToggle(
                    obscure: _obscureNew,
                    onPressed: () => setState(() => _obscureNew = !_obscureNew),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _confirmCtrl,
                obscureText: _obscureConfirm,
                enabled: !_submitting,
                decoration: InputDecoration(
                  labelText: 'Confirm Password',
                  border: const OutlineInputBorder(),
                  errorText: mismatch ? 'Passwords do not match' : null,
                  suffixIcon: PasswordVisibilityToggle(
                    obscure: _obscureConfirm,
                    onPressed: () =>
                        setState(() => _obscureConfirm = !_obscureConfirm),
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: cs.error)),
              ],
              const SizedBox(height: 20),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: (_isFormValid && !_submitting) ? _submit : null,
                  child: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Change Password'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
