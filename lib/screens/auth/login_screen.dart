import 'package:dio/dio.dart';
import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/features/key_vault/bip39_service.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/providers/update_provider.dart';
import 'package:flexiyo/services/google_auth_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/auth/auth_background.dart';
import 'package:flexiyo/widgets/auth/auth_text_field.dart';
import 'package:flexiyo/widgets/auth/password_visibility_toggle.dart';
import 'package:flexiyo/widgets/google_sign_in/google_sign_in_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:url_launcher/url_launcher.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  String? _error;
  bool _submitting = false;
  bool _googleSubmitting = false;

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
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
        if (lower.contains('timeout')) {
          return 'Connection timed out. Please try again.';
        }
        return 'Cannot connect to server. Please check your internet connection.';
      }

      if (msg.isNotEmpty &&
          msg != 'Request failed' &&
          msg != 'Unauthorized' &&
          msg != 'Not found' &&
          msg != 'Network error') {
        return msg;
      }
      if (error is UnauthorizedException || lower.contains('unauthorized')) {
        return 'Invalid credentials';
      }
      if (error is NotFoundException || lower.contains('not found')) {
        return 'Account not found. Please check your username.';
      }
    }

    final strLower = error.toString().toLowerCase();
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

    return 'Invalid credentials';
  }

  Future<void> _submit() async {
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = 'Please enter both your username and password.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final needsRecoveryUnlock = await ref.read(authProvider.notifier).login(
            username: username,
            password: password,
          );
      if (!mounted) return;
      if (needsRecoveryUnlock) {
        final proceed = await _promptPassphraseAndRegisterDevice();
        if (!mounted || !proceed) return;
      }
      context.go('/chats');
    } catch (error) {
      if (!mounted) return;
      _passwordController.clear();
      setState(() => _error = _formatError(error));
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _handleGoogleResult(GoogleAuthResult googleResult) async {
    if (_submitting || _googleSubmitting) return;
    final idToken = googleResult.idToken;
    if (idToken == null || idToken.isEmpty) {
      setState(() => _error = 'Google did not return a valid ID token.');
      return;
    }
    setState(() {
      _googleSubmitting = true;
      _error = null;
    });

    try {
      final needsRecoveryUnlock =
          await ref.read(authProvider.notifier).loginWithGoogle(
                idToken: idToken,
              );

      if (!mounted) return;
      if (needsRecoveryUnlock) {
        final proceed = await _promptPassphraseAndRegisterDevice();
        if (!mounted || !proceed) return;
      }
      context.go('/chats');
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _formatError(e));
    } finally {
      if (mounted) {
        setState(() => _googleSubmitting = false);
      }
    }
  }

  Future<bool> _confirmCreateNewVault({required bool willRemoveOldest}) async {
    final confirmed = await showAppPopup<bool>(
      context: context,
      barrierDismissible: false,
      maxWidth: 420,
      builder: (ctx) => AppPopup(
        title: willRemoveOldest
            ? 'Replace oldest Key Vault?'
            : 'Start a new Key Vault?',
        showCloseButton: false,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: willRemoveOldest
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(willRemoveOldest ? 'Remove oldest & continue' : 'Create new'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            willRemoveOldest
                ? 'You already have 3 saved Key Vaults. Creating a new one will permanently remove your oldest saved vault.'
                : 'A new Key Vault will protect your future chats. You can keep up to 2 older vaults in Settings to unlock past messages later.',
            style: const TextStyle(height: 1.45),
          ),
        ),
      ),
    );
    return confirmed == true;
  }

  Future<bool> _skipAndCreateNewVault(String userId) async {
    final confirmed = await _confirmCreateNewVault(willRemoveOldest: false);
    if (!confirmed || !mounted) return false;

    final vaultService = KeyVaultService(ref.read(secureKeysProvider));
    final mk = KeyVaultCrypto.generateMasterKey();
    try {
      final bip39 = await Bip39Service.loadFromAsset();
      final mnemonic = bip39.generateMnemonic();
      final blob = await KeyVaultCrypto.wrapMasterKey(
        userId: userId,
        masterKey: mk,
        mnemonic: mnemonic,
      );
      Map<String, dynamic> created;
      try {
        created = await vaultService.renewVault(blob: blob);
      } on DioException catch (e) {
        final data = e.response?.data;
        final code = data is Map<String, dynamic> ? data['code'] : null;
        if (e.response?.statusCode == 409 && code == 'VAULT_LIMIT_REACHED') {
          if (!mounted) return false;
          final confirmDelete =
              await _confirmCreateNewVault(willRemoveOldest: true);
          if (!confirmDelete) return false;
          created = await vaultService.renewVault(
            blob: blob,
            confirmDeleteOldest: true,
          );
        } else {
          rethrow;
        }
      }
      final vaultId = created['vaultId'] as String?;
      final version = (created['version'] as num?)?.toInt() ?? 1;
      await vaultService.storeMasterKey(mk, userId: userId, vaultId: vaultId);
      await vaultService.storePassphraseCache(
        userId: userId,
        mnemonic: mnemonic,
        vaultVersion: version,
        vaultId: vaultId,
      );
      await ref.read(chatCryptoProvider).ensureDeviceRegistered(userId: userId);
      ref
          .read(authProvider.notifier)
          .clearVaultUnlockRequired(primaryVaultId: vaultId);
      return true;
    } finally {
      KeyVaultCrypto.zeroBytes(mk);
    }
  }

  Future<bool> _promptPassphraseAndRegisterDevice() async {
    final authState = ref.read(authProvider);
    final userId = authState.user?.id;
    if (userId == null || userId.isEmpty) return true;
    final recoveryEnabled = authState.isServerRecoveryEnabled;

    final phraseCtrl = TextEditingController();
    var busy = false;
    var obscure = true;
    String? dialogError;

    try {
      final recovered = await showAppPopup<bool>(
        context: context,
        barrierDismissible: false,
        maxWidth: 420,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              final phrase = phraseCtrl.text.trim();
              if (phrase.isEmpty) {
                setDialogState(
                  () => dialogError = 'Enter your Key Vault passphrase.',
                );
                return;
              }
              setDialogState(() {
                busy = true;
                dialogError = null;
              });
              try {
                final vaultService =
                    KeyVaultService(ref.read(secureKeysProvider));
                final vault = await vaultService.getVault();
                if (vault == null) {
                  throw StateError('No Key Vault found for this account.');
                }
                final blob = EncryptedVaultBlob.fromJson(vault);
                final mk = await KeyVaultCrypto.unwrapMasterKey(
                  userId: userId,
                  mnemonic: phrase,
                  blob: blob,
                );
                final vaultId = vault['vaultId'] as String?;
                try {
                  await vaultService.storeMasterKey(
                    mk,
                    userId: userId,
                    vaultId: vaultId,
                  );
                  final version = (vault['version'] as num?)?.toInt() ?? 1;
                  await vaultService.storePassphraseCache(
                    userId: userId,
                    mnemonic: phrase,
                    vaultVersion: version,
                    vaultId: vaultId,
                  );
                } finally {
                  KeyVaultCrypto.zeroBytes(mk);
                }
                await ref
                    .read(chatCryptoProvider)
                    .ensureDeviceRegistered(userId: userId);
                ref
                    .read(authProvider.notifier)
                    .clearVaultUnlockRequired(primaryVaultId: vaultId);
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              } catch (e) {
                setDialogState(() {
                  busy = false;
                  dialogError = _formatError(e);
                });
              }
            }

            return AppPopup(
              title: 'Unlock your chats',
              showCloseButton: false,
              actions: [
                TextButton(
                  onPressed: busy || !recoveryEnabled
                      ? null
                      : () {
                          Navigator.of(ctx).pop(false);
                          context.go('/settings/vault/recover');
                        },
                  child: const Text('Forgot passphrase'),
                ),
                FilledButton(
                  onPressed: busy ? null : submit,
                  child: busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Unlock'),
                ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Enter your Key Vault passphrase to unlock your past messages on this device.',
                      style: TextStyle(height: 1.4),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: phraseCtrl,
                      obscureText: obscure,
                      enabled: !busy,
                      decoration: InputDecoration(
                        labelText: 'Key Vault passphrase',
                        border: const OutlineInputBorder(),
                        errorText: dialogError,
                        suffixIcon: PasswordVisibilityToggle(
                          obscure: obscure,
                          onPressed: () =>
                              setDialogState(() => obscure = !obscure),
                        ),
                      ),
                      onSubmitted: (_) => submit(),
                    ),
                    if (!recoveryEnabled) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Recovery is turned off for this account.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: busy
                            ? null
                            : () async {
                                setDialogState(() {
                                  busy = true;
                                  dialogError = null;
                                });
                                try {
                                  final created =
                                      await _skipAndCreateNewVault(userId);
                                  if (created && ctx.mounted) {
                                    Navigator.of(ctx).pop(true);
                                  }
                                } catch (e) {
                                  setDialogState(
                                    () => dialogError = _formatError(e),
                                  );
                                } finally {
                                  if (ctx.mounted) {
                                    setDialogState(() => busy = false);
                                  }
                                }
                              },
                        child: const Text('Skip & create new Key Vault'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
      return recovered ?? false;
    } finally {
      phraseCtrl.dispose();
    }
  }

  void _handleGoogleError(Object error) {
    if (!mounted) return;
    setState(() => _error = _formatError(error));
  }

  @override
  Widget build(BuildContext context) {
    final isAuthenticated =
        ref.watch(authProvider.select((s) => s.isAuthenticated));
    if (isAuthenticated) {
      WidgetsBinding.instance.addPostFrameCallback((_) => context.go('/chats'));
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AuthBackground(
      child: Stack(
        children: [
          Center(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 380,
                    minHeight: constraints.maxHeight - 32,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Top Centered Logo
                          const Center(child: FlexiyoLogo(size: 84)),
                          const SizedBox(height: 20),

                          // Title & Subtitle
                          Center(
                            child: Text(
                              'Welcome back',
                              style: TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.bold,
                                letterSpacing: -0.4,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF18181B),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Center(
                            child: Text(
                              'Encrypted Messaging · Optional Strict E2EE',
                              style: TextStyle(
                                fontSize: 13,
                                color: isDark ? Colors.white60 : Colors.black54,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ),
                          const SizedBox(height: 28),

                          // Username / Email input field
                          AuthTextField(
                            label: 'Username, email or mobile number',
                            controller: _usernameController,
                            textInputAction: TextInputAction.next,
                          ),
                          const SizedBox(height: 12),

                          // Password input field
                          AuthTextField(
                            label: 'Password',
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _submit(),
                            trailing: PasswordVisibilityToggle(
                              obscure: _obscurePassword,
                              onPressed: () => setState(
                                  () => _obscurePassword = !_obscurePassword),
                            ),
                          ),

                          // Error alert badge
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF2C1517)
                                    : const Color(0xFFFFECEF),
                                borderRadius: BorderRadius.circular(10),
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
                                      _error!,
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

                          const SizedBox(height: 18),

                          // Primary Log in Button
                          SizedBox(
                            height: 48,
                            child: ElevatedButton(
                              onPressed: (_submitting || _googleSubmitting)
                                  ? null
                                  : _submit,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primary,
                                disabledBackgroundColor:
                                    AppTheme.primary.withValues(alpha: 0.5),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(24),
                                ),
                              ),
                              child: _submitting
                                  ? const Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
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
                                          'Logging in…',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 15,
                                          ),
                                        ),
                                      ],
                                    )
                                  : const Text(
                                      'Log in',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 15,
                                      ),
                                    ),
                            ),
                          ),

                          const SizedBox(height: 12),

                          // Forgot Password Link
                          Center(
                            child: TextButton(
                              onPressed: () => context.push('/forgot-password'),
                              child: Text(
                                'Forgotten password?',
                                style: TextStyle(
                                  color:
                                      isDark ? Colors.white70 : Colors.black87,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 28),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Google Sign In Button
                          GoogleSignInButton(
                            busy: _googleSubmitting,
                            onResult: _handleGoogleResult,
                            onError: _handleGoogleError,
                          ),

                          const SizedBox(height: 18),

                          // Bottom Outlined "Create new account" Button
                          SizedBox(
                            height: 46,
                            child: OutlinedButton(
                              onPressed: () => context.go('/register'),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(
                                    color: AppTheme.primary, width: 1.2),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(23),
                                ),
                              ),
                              child: const Text(
                                'Create new account',
                                style: TextStyle(
                                  color: AppTheme.primary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ),

                          const SizedBox(height: 20),

                          // Flexiyo text on bottom
                          Center(
                            child: Text(
                              'Flexiyo',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                letterSpacing: -0.2,
                                color: isDark ? Colors.white54 : Colors.black45,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: SafeArea(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedDownload04,
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                    tooltip: 'Download / Update',
                    onPressed: () => ref
                        .read(updateControllerProvider.notifier)
                        .openUnifiedDialog(),
                  ),
                  Builder(
                    builder: (menuContext) => IconButton(
                      tooltip: 'Legal & Safety',
                      icon: Icon(
                        Icons.more_vert_rounded,
                        color: isDark ? Colors.white70 : Colors.black54,
                      ),
                      onPressed: () async {
                        final selected = await showFlexiyoContextMenu(
                          context: context,
                          anchor: FlexiyoContextMenuAnchor.fromContext(menuContext),
                          align: FlexiyoContextMenuAlign.right,
                          items: const [
                            FlexiyoContextMenuItem(
                              id: 'https://flexiyo.kkrx.dev/child-safety',
                              label: 'Child Safety Standards',
                              icon: HugeIcons.strokeRoundedShield01,
                            ),
                            FlexiyoContextMenuItem(
                              id: 'https://flexiyo.kkrx.dev/terms',
                              label: 'Terms of Use',
                              icon: HugeIcons.strokeRoundedFile01,
                            ),
                            FlexiyoContextMenuItem(
                              id: 'https://flexiyo.kkrx.dev/privacy',
                              label: 'Privacy Policy',
                              icon: HugeIcons.strokeRoundedLockPassword,
                            ),
                            FlexiyoContextMenuItem(
                              id: 'https://flexiyo.kkrx.dev/delete-account',
                              label: 'Delete Account',
                              icon: HugeIcons.strokeRoundedDelete02,
                              destructive: true,
                            ),
                          ],
                        );
                        if (selected != null) {
                          await launchUrl(
                            Uri.parse(selected),
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
