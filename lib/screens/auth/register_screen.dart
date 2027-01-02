import 'dart:async';
import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/google_auth_service.dart';
import 'package:flexiyo/widgets/auth/auth_background.dart';
import 'package:flexiyo/widgets/auth/auth_text_field.dart';
import 'package:flexiyo/widgets/auth/email_verification_form.dart';
import 'package:flexiyo/widgets/google_sign_in/google_sign_in_button.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:url_launcher/url_launcher.dart';

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({
    super.key,
    this.googleIdToken,
    this.googleEmail,
    this.googleName,
  });

  final String? googleIdToken;
  final String? googleEmail;
  final String? googleName;

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  int _step = 1;
  String? _googleIdToken;

  // Step 1: Username
  final _usernameController = TextEditingController();
  Timer? _debounceTimer;
  bool _isCheckingUsername = false;
  bool _isUsernameAvailable = false;
  String? _usernameError;
  bool _googleSubmitting = false;

  // Step 2: Password
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _rememberLoginInfo = true;
  bool _acceptedTerms = false;
  bool _isCreatingAccount = false;
  String? _passwordError;

  String _deriveGoogleUsername({String? email, String? name}) {
    final emailPrefix =
        (email != null && email.contains('@')) ? email.split('@').first : email;
    final candidateRaw = (emailPrefix != null && emailPrefix.trim().isNotEmpty)
        ? emailPrefix
        : (name ?? '');
    var cleaned =
        candidateRaw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_.]'), '');
    cleaned = cleaned.replaceAll(RegExp(r'\.{2,}'), '.');
    cleaned = cleaned.replaceAll(RegExp(r'^\.+|\.+$'), '');
    if (cleaned.length > 30) cleaned = cleaned.substring(0, 30);
    cleaned = cleaned.replaceAll(RegExp(r'\.+$'), '');
    return cleaned;
  }

  @override
  void initState() {
    super.initState();
    _googleIdToken = widget.googleIdToken;
    if (_googleIdToken != null && _googleIdToken!.isNotEmpty) {
      final derived = _deriveGoogleUsername(
        email: widget.googleEmail,
        name: widget.googleName,
      );
      if (derived.isNotEmpty) {
        _usernameController.text = derived;
      }
      _step = 2;
    }
    _usernameController.addListener(_onUsernameChanged);
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _usernameController.removeListener(_onUsernameChanged);
    _usernameController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  // Step 1: Live Username Validation & Availability Check

  void _onUsernameChanged() {
    _debounceTimer?.cancel();
    final raw = _usernameController.text.trim();

    if (raw.isEmpty) {
      setState(() {
        _isCheckingUsername = false;
        _isUsernameAvailable = false;
        _usernameError = null;
      });
      return;
    }

    if (raw.length < 3) {
      setState(() {
        _isCheckingUsername = false;
        _isUsernameAvailable = false;
        _usernameError = 'Username must be at least 3 characters.';
      });
      return;
    }

    if (raw.length > 30) {
      setState(() {
        _isCheckingUsername = false;
        _isUsernameAvailable = false;
        _usernameError = 'Username must be at most 30 characters.';
      });
      return;
    }

    if (!RegExp(r'^[a-zA-Z0-9_.]+$').hasMatch(raw)) {
      setState(() {
        _isCheckingUsername = false;
        _isUsernameAvailable = false;
        _usernameError =
            'Username may only contain letters, numbers, underscores, and dots.';
      });
      return;
    }

    if (raw.startsWith('.') || raw.endsWith('.')) {
      setState(() {
        _isCheckingUsername = false;
        _isUsernameAvailable = false;
        _usernameError = 'Username cannot start or end with a dot.';
      });
      return;
    }

    setState(() {
      _isCheckingUsername = true;
      _usernameError = null;
    });

    _debounceTimer = Timer(const Duration(milliseconds: 350), () async {
      await _checkUsernameAvailability(raw);
    });
  }

  Future<void> _checkUsernameAvailability(String username) async {
    try {
      final apiService = ref.read(apiServiceProvider);
      final result = await apiService.checkUsernameAvailability(username);

      if (!mounted || _usernameController.text.trim() != username) return;

      final isAvailable = result['available'] == true;
      final message = result['message'] as String?;

      setState(() {
        _isCheckingUsername = false;
        _isUsernameAvailable = isAvailable;
        if (!isAvailable) {
          _usernameError =
              message ?? 'The username $username is not available.';
        } else {
          _usernameError = null;
        }
      });
    } catch (e) {
      if (!mounted || _usernameController.text.trim() != username) return;
      setState(() {
        _isCheckingUsername = false;
        _isUsernameAvailable = false;
        _usernameError = _formatError(e);
      });
    }
  }

  Future<void> _handleStep1Next() async {
    final username = _usernameController.text.trim();
    if (username.isEmpty) {
      setState(() => _usernameError = 'Please enter a username.');
      return;
    }
    if (_isCheckingUsername) return;

    if (!_isUsernameAvailable) {
      setState(() => _isCheckingUsername = true);
      await _checkUsernameAvailability(username);
      if (!_isUsernameAvailable) return;
    }

    setState(() {
      _step = 2;
      _passwordError = null;
    });
  }

  Future<void> _handleGoogleResult(GoogleAuthResult googleResult) async {
    final idToken = googleResult.idToken;
    if (idToken == null || idToken.isEmpty) {
      setState(
          () => _usernameError = 'Google did not return a valid ID token.');
      return;
    }
    setState(() {
      _googleSubmitting = true;
      _usernameError = null;
    });

    try {
      final res = await ref.read(authProvider.notifier).loginWithGoogle(
            idToken: idToken,
          );

      if (!mounted) return;
      if (res.requiresSignup) {
        final derived = _deriveGoogleUsername(
          email: res.email,
          name: res.name,
        );
        _usernameController.removeListener(_onUsernameChanged);
        if (derived.isNotEmpty) {
          _usernameController.text = derived;
        }
        _usernameController.addListener(_onUsernameChanged);
        setState(() {
          _googleIdToken = idToken;
          _usernameError = null;
          _passwordError = null;
          _step = 2;
        });
        return;
      }
      ref.read(authProvider.notifier).completeOnboarding();
      if (res.needsUnlock) {
        context.go('/settings/vault');
      } else {
        context.go('/inbox');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _usernameError = _formatError(e));
    } finally {
      if (mounted) {
        setState(() => _googleSubmitting = false);
      }
    }
  }

  void _handleGoogleError(Object error) {
    if (!mounted) return;
    setState(() => _usernameError = _formatError(error));
  }

  // Step 2: Password Creation & Registration

  Future<void> _handleCreateAccount() async {
    final password = _passwordController.text;
    final confirmPassword = _confirmPasswordController.text;

    if (password.length < 8) {
      setState(() =>
          _passwordError = 'Password must be at least 8 characters long.');
      return;
    }

    if (password != confirmPassword) {
      setState(() => _passwordError = 'Passwords do not match.');
      return;
    }

    if (!_acceptedTerms) {
      setState(() => _passwordError =
          'Please accept the Terms of Use, Privacy Policy, and Child Safety Standards to continue.');
      return;
    }

    setState(() {
      _isCreatingAccount = true;
      _passwordError = null;
    });

    try {
      final username = _usernameController.text.trim();
      final googleIdToken = _googleIdToken;
      if (googleIdToken != null && googleIdToken.isNotEmpty) {
        await ref.read(authProvider.notifier).completeGoogleSignup(
              idToken: googleIdToken,
              username: username,
              password: password,
            );
        if (!mounted) return;
        setState(() => _isCreatingAccount = false);
        context.go('/inbox');
        return;
      }
      await ref.read(authProvider.notifier).register(
            username: username,
            password: password,
          );

      if (!mounted) return;
      setState(() {
        _isCreatingAccount = false;
        _step = 3;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isCreatingAccount = false;
        _passwordError = _formatError(error);
      });
    }
  }

  void _showRememberInfoDialog() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: isDark ? AppTheme.bgDarkElevated : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Remember Login Info',
          style: TextStyle(
            color: isDark ? Colors.white : const Color(0xFF18181B),
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Your credentials and cryptographic encryption keys will be securely saved on this device so you can sign in automatically without entering your password every time.\n\nYou can sign out anytime in Settings.',
          style: TextStyle(
            color: isDark ? Colors.white70 : Colors.black87,
            fontSize: 14,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK',
                style: TextStyle(
                    color: AppTheme.primary, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _finishOnboarding() {
    ref.read(authProvider.notifier).completeOnboarding();
    context.go('/inbox');
  }

  // Navigation & Helpers

  void _handleBack() {
    if (_step == 1) {
      context.go('/login');
    } else if (_step == 2) {
      setState(() => _step = 1);
    } else if (_step == 3) {
      _finishOnboarding();
    }
  }

  String _formatError(Object error) {
    if (error is FlexiyoException) {
      final msg = error.message.trim();
      final lower = msg.toLowerCase();

      if (error is NetworkException ||
          lower.contains('failed host lookup') ||
          lower.contains('nodename nor servname') ||
          lower.contains('socketexception') ||
          lower.contains('connection refused') ||
          lower.contains('connection error')) {
        return 'Cannot connect to server. Please check your internet connection.';
      }

      if (msg.isNotEmpty &&
          msg != 'Request failed' &&
          msg != 'Registration failed' &&
          msg != 'Network error') {
        return msg;
      }
    }

    final strLower = error.toString().toLowerCase();
    if (strLower.contains('already exists') || strLower.contains('taken')) {
      return 'That username is already taken. Please choose another.';
    }
    if (strLower.contains('failed host lookup') ||
        strLower.contains('nodename nor servname') ||
        strLower.contains('socketexception')) {
      return 'Cannot connect to server. Please check your internet connection.';
    }

    final raw = error.toString();
    final cleaned = raw
        .replaceAll(RegExp(r'^Exception:\s*'), '')
        .replaceAll(RegExp(r'^FlexiyoException(\(\d*\))?:\s*'), '')
        .trim();
    if (cleaned.isNotEmpty &&
        !cleaned.toLowerCase().contains('request failed')) {
      return cleaned;
    }
    return 'Action failed. Please try again.';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AuthBackground(
      showBackArrow: true,
      onBack: _handleBack,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 150),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: child,
              ),
              child: _buildCurrentStep(isDark),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCurrentStep(bool isDark) {
    switch (_step) {
      case 1:
        return _buildStep1Username(isDark);
      case 2:
        return _buildStep2Password(isDark);
      case 3:
      default:
        return _buildStep3Email(isDark);
    }
  }

  // STEP 1: CREATE A USERNAME
  Widget _buildStep1Username(bool isDark) {
    final hasText = _usernameController.text.trim().isNotEmpty;
    final hasError = _usernameError != null;
    final isAvailable = _isUsernameAvailable && hasText && !hasError;

    return Column(
      key: const ValueKey(1),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Title
        Text(
          'Create a username',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.5,
            color: isDark ? Colors.white : const Color(0xFF18181B),
          ),
        ),
        const SizedBox(height: 10),

        // Subtitle
        Text(
          'To begin creating an account, add a username or use our suggestion. You can change this at any time.',
          style: TextStyle(
            fontSize: 14,
            height: 1.4,
            color: isDark ? Colors.white70 : Colors.black87,
          ),
        ),
        const SizedBox(height: 28),

        // Username input field with floating label
        AuthTextField(
          label: 'Username',
          controller: _usernameController,
          autofocus: true,
          hasError: hasError,
          isAvailable: isAvailable,
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => _handleStep1Next(),
          trailing: _isCheckingUsername
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.0,
                    color: AppTheme.primary,
                  ),
                )
              : (hasError
                  ? const HugeIcon(
                      icon: HugeIcons.strokeRoundedAlertCircle,
                      color: Color(0xFFED4956),
                      size: 24,
                    )
                  : (isAvailable
                      ? const HugeIcon(
                          icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                          color: Color(0xFF22C55E),
                          size: 24,
                        )
                      : null)),
        ),

        // Error message below input box
        if (hasError) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              _usernameError!,
              style: const TextStyle(
                color: Color(0xFFED4956),
                fontSize: 13,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ],

        const SizedBox(height: 24),

        // Next Button
        SizedBox(
          height: 48,
          child: ElevatedButton(
            onPressed:
                isAvailable && !_isCheckingUsername ? _handleStep1Next : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primary,
              disabledBackgroundColor: AppTheme.primary.withValues(alpha: 0.35),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
            child: const Text(
              'Next',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
          ),
        ),

        const SizedBox(height: 28),

        // Divider:, OR
        Row(
          children: [
            Expanded(
              child: Container(
                height: 1,
                color: (isDark ? Colors.white : Colors.black)
                    .withValues(alpha: 0.12),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                'OR',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white38 : Colors.black38,
                  letterSpacing: 1.0,
                ),
              ),
            ),
            Expanded(
              child: Container(
                height: 1,
                color: (isDark ? Colors.white : Colors.black)
                    .withValues(alpha: 0.12),
              ),
            ),
          ],
        ),

        const SizedBox(height: 20),

        // Google Sign Up Button
        GoogleSignInButton(
          busy: _googleSubmitting,
          signUp: true,
          onResult: _handleGoogleResult,
          onError: _handleGoogleError,
        ),

        const SizedBox(height: 28),

        // Already have an account? Log in
        Center(
          child: TextButton(
            onPressed: () => context.go('/login'),
            child: RichText(
              text: TextSpan(
                style: const TextStyle(fontSize: 14),
                children: [
                  TextSpan(
                    text: 'Already have an account? ',
                    style: TextStyle(
                        color: isDark ? Colors.white54 : Colors.black54),
                  ),
                  const TextSpan(
                    text: 'Log in',
                    style: TextStyle(
                      color: AppTheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // STEP 2: CREATE A PASSWORD
  Widget _buildStep2Password(bool isDark) {
    return Column(
      key: const ValueKey(2),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Title
        Text(
          'Create a password',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.5,
            color: isDark ? Colors.white : const Color(0xFF18181B),
          ),
        ),
        const SizedBox(height: 10),

        // Subtitle
        Text(
          'Create a password with at least 8 letters and numbers that others cannot guess. You will use it to log into your Flexiyo account.',
          style: TextStyle(
            fontSize: 14,
            height: 1.4,
            color: isDark ? Colors.white70 : Colors.black87,
          ),
        ),
        const SizedBox(height: 28),

        // Password Input Box
        AuthTextField(
          label: 'Password',
          controller: _passwordController,
          obscureText: _obscurePassword,
          autofocus: true,
          textInputAction: TextInputAction.next,
          trailing: IconButton(
            icon: HugeIcon(
              icon: _obscurePassword
                  ? HugeIcons.strokeRoundedViewOff
                  : HugeIcons.strokeRoundedView,
              size: 20,
              color: isDark ? Colors.white54 : Colors.black54,
            ),
            onPressed: () =>
                setState(() => _obscurePassword = !_obscurePassword),
          ),
        ),

        const SizedBox(height: 14),

        // Confirm Password Input Box
        AuthTextField(
          label: 'Confirm password',
          controller: _confirmPasswordController,
          obscureText: _obscureConfirmPassword,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleCreateAccount(),
          trailing: IconButton(
            icon: HugeIcon(
              icon: _obscureConfirmPassword
                  ? HugeIcons.strokeRoundedViewOff
                  : HugeIcons.strokeRoundedView,
              size: 20,
              color: isDark ? Colors.white54 : Colors.black54,
            ),
            onPressed: () => setState(
                () => _obscureConfirmPassword = !_obscureConfirmPassword),
          ),
        ),

        // Error message
        if (_passwordError != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF2C1517) : const Color(0xFFFFECEF),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFFED4956)
                    .withValues(alpha: isDark ? 0.5 : 0.3),
                width: 1.0,
              ),
            ),
            child: Row(
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedAlertCircle,
                  color: Color(0xFFED4956),
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _passwordError!,
                    style: const TextStyle(
                      color: Color(0xFFED4956),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 16),

        // "Remember login info" checkbox (matches screenshot)
        Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: _rememberLoginInfo,
                activeColor: AppTheme.primary,
                checkColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                onChanged: (val) =>
                    setState(() => _rememberLoginInfo = val ?? true),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GestureDetector(
                onTap: _showRememberInfoDialog,
                child: RichText(
                  text: TextSpan(
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                    children: const [
                      TextSpan(text: 'Remember login info. '),
                      TextSpan(
                        text: 'Learn more',
                        style: TextStyle(
                          color: AppTheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 12),

        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: _acceptedTerms,
                activeColor: AppTheme.primary,
                checkColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                onChanged: (val) =>
                    setState(() => _acceptedTerms = val ?? false),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: isDark ? Colors.white70 : Colors.black87,
                  ),
                  children: [
                    const TextSpan(text: 'I agree to the '),
                    TextSpan(
                      text: 'Terms of Use & Community Guidelines',
                      style: const TextStyle(
                        color: AppTheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                      recognizer: TapGestureRecognizer()
                        ..onTap = () => launchUrl(
                              Uri.parse('https://flexiyo.kkrx.dev/terms'),
                              mode: LaunchMode.externalApplication,
                            ),
                    ),
                    const TextSpan(text: ', '),
                    TextSpan(
                      text: 'Privacy Policy',
                      style: const TextStyle(
                        color: AppTheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                      recognizer: TapGestureRecognizer()
                        ..onTap = () => launchUrl(
                              Uri.parse('https://flexiyo.kkrx.dev/privacy'),
                              mode: LaunchMode.externalApplication,
                            ),
                    ),
                    const TextSpan(text: ', and '),
                    TextSpan(
                      text: 'Child Safety Standards',
                      style: const TextStyle(
                        color: AppTheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                      recognizer: TapGestureRecognizer()
                        ..onTap = () => launchUrl(
                              Uri.parse(
                                'https://flexiyo.kkrx.dev/child-safety',
                              ),
                              mode: LaunchMode.externalApplication,
                            ),
                    ),
                    const TextSpan(text: '.'),
                  ],
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 28),

        // "Create Account" Button (Curved pill button matching "Create new account")
        SizedBox(
          height: 48,
          child: ElevatedButton(
            onPressed: (_isCreatingAccount || !_acceptedTerms)
                ? null
                : _handleCreateAccount,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primary,
              disabledBackgroundColor: AppTheme.primary.withValues(alpha: 0.5),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
            child: _isCreatingAccount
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
                        'Creating account…',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  )
                : const Text(
                    'Create Account',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  // STEP 3: OPTIONAL EMAIL STEP
  Widget _buildStep3Email(bool isDark) {
    return EmailVerificationForm(
      key: const ValueKey(3),
      username: _usernameController.text.trim(),
      showSkip: true,
      onSkip: _finishOnboarding,
      onVerified: _finishOnboarding,
    );
  }
}
