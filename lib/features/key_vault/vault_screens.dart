import 'dart:async';

import 'package:flexiyo/core/screen_security.dart';
import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/widgets/common/flexiyo_gap.dart';
import 'package:flexiyo/features/key_vault/bip39_service.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/providers/app_lock_provider.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/widgets/settings/app_lock_keypad.dart';
import 'package:flexiyo/services/app_lock_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

typedef UnlockVaultScreen = UnlockKeyVaultScreen;
typedef SetupKeyVaultScreen = UnlockKeyVaultScreen;

const String _vaultWebStorageWarning =
    "Your browser storage is less protected than a phone's built-in secure storage.";

String formatVaultError(Object error, {required String fallback}) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map) {
      final serverErr = data['error'] ?? data['message'];
      if (serverErr is String && serverErr.trim().isNotEmpty) {
        return serverErr.trim();
      }
    }
    final status = error.response?.statusCode;
    if (status == 400) {
      return 'Invalid request. Please check your details and try again.';
    }
    if (status == 401) {
      return 'Incorrect password or expired session. Please try again.';
    }
    if (status == 403) {
      return 'Verification failed or expired. Please request a new code.';
    }
    if (status == 409) {
      return 'Your Key Vault was updated on another device. Refresh and try again.';
    }
    if (status == 429) {
      return 'Too many attempts. Please wait a bit and try again.';
    }
    if (status != null && status >= 500) {
      return 'Server error. Please try again shortly.';
    }
    if (error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return 'Cannot connect to server. Please check your internet connection.';
    }
  }
  return fallback;
}

Future<void> showVaultWebUnavailablePopup(
  BuildContext context, {
  required String feature,
}) {
  return showAppPopup<void>(
    context: context,
    maxWidth: 420,
    builder: (dialogContext) => AppPopup(
      title: 'Key Vault unavailable on web',
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Got it'),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
        child: Text(
          '$_vaultWebStorageWarning $feature is only available in the mobile or desktop app.',
          style: const TextStyle(height: 1.45),
        ),
      ),
    ),
  );
}

class WebVaultUnavailableScreen extends StatefulWidget {
  const WebVaultUnavailableScreen({
    super.key,
    required this.title,
    required this.feature,
    this.fallbackRoute = '/settings/vault/passphrase',
  });

  final String title;
  final String feature;
  final String fallbackRoute;

  @override
  State<WebVaultUnavailableScreen> createState() =>
      _WebVaultUnavailableScreenState();
}

class _WebVaultUnavailableScreenState extends State<WebVaultUnavailableScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        showVaultWebUnavailablePopup(context, feature: widget.feature);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: FlexiyoAppBar(
        title: widget.title,
        fallbackRoute: widget.fallbackRoute,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_outline_rounded, size: 40, color: cs.primary),
              const SizedBox(height: 16),
              Text(
                widget.title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '$_vaultWebStorageWarning ${widget.feature} is only available in the mobile or desktop app.',
                textAlign: TextAlign.center,
                style: const TextStyle(height: 1.45),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go(widget.fallbackRoute);
                  }
                },
                child: const Text('Go back'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<bool> _verifyLocalOwner(BuildContext context, WidgetRef ref) async {
  final lock = ref.read(appLockProvider);
  final notifier = ref.read(appLockProvider.notifier);
  if (lock.mode == AppLockMode.pin) {
    String? errorText;
    var shakeTrigger = 0;
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        fullscreenDialog: true,
        builder: (routeCtx) => StatefulBuilder(
          builder: (routeCtx, setPinState) => Scaffold(
            appBar: AppBar(
              leading: IconButton(
                onPressed: () => Navigator.of(routeCtx).pop(false),
                icon: const HugeIcon(icon: HugeIcons.strokeRoundedCancel01),
              ),
            ),
            body: AppLockPinView(
              title: 'Enter App Lock PIN',
              subtitle: 'Verify your identity to continue',
              errorText: errorText,
              shakeTrigger: shakeTrigger,
              onSubmit: (pin) async {
                final verified = await notifier.verifyPin(pin);
                if (verified) {
                  if (routeCtx.mounted) Navigator.of(routeCtx).pop(true);
                  return true;
                }
                if (routeCtx.mounted) {
                  setPinState(() {
                    errorText = 'Incorrect PIN. Please try again.';
                    shakeTrigger++;
                  });
                }
                return false;
              },
            ),
          ),
        ),
      ),
    );
    return ok == true;
  }

  return notifier.authenticateSystem(reason: 'Verify identity for Key Vault');
}

class _PassphraseBox extends StatelessWidget {
  const _PassphraseBox({
    required this.revealed,
    required this.passphrase,
    required this.copied,
    required this.onShow,
    required this.onCopy,
  });

  final bool revealed;
  final String? passphrase;
  final bool copied;
  final VoidCallback onShow;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasPhrase = passphrase != null && passphrase!.isNotEmpty;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: !(revealed && hasPhrase)
          ? Row(
              children: [
                const Expanded(
                  child: Text('•••• •••• •••• ••••'),
                ),
                FilledButton.tonalIcon(
                  onPressed: onShow,
                  icon: const HugeIcon(
                    icon: HugeIcons.strokeRoundedView,
                    size: 18,
                  ),
                  label: const Text('Show passphrase'),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'Tip: Save this in your password manager',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy',
                      icon: HugeIcon(
                        icon: copied
                            ? HugeIcons.strokeRoundedCheckmarkCircle02
                            : HugeIcons.strokeRoundedCopy01,
                        color: copied ? Colors.green : null,
                        size: 20,
                      ),
                      onPressed: onCopy,
                    ),
                  ],
                ),
                SelectableText(
                  passphrase!,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
    );
  }
}

Future<bool> showNewPassphraseModal(
  BuildContext context, {
  required String mnemonic,
  String title = 'Save your Key Vault passphrase',
  String subtitle =
      'You can access your passphrase in Settings > Flexiyo Accounts > Key Vault.',
}) async {
  final result = await showAppPopup<bool>(
    context: context,
    barrierDismissible: false,
    maxWidth: 440,
    builder: (_) => _NewPassphrasePopup(
      mnemonic: mnemonic,
      title: title,
      subtitle: subtitle,
    ),
  );
  return result == true;
}

class _NewPassphrasePopup extends ConsumerStatefulWidget {
  const _NewPassphrasePopup({
    required this.mnemonic,
    required this.title,
    required this.subtitle,
  });

  final String mnemonic;
  final String title;
  final String subtitle;

  @override
  ConsumerState<_NewPassphrasePopup> createState() =>
      _NewPassphrasePopupState();
}

class _NewPassphrasePopupState extends ConsumerState<_NewPassphrasePopup> {
  bool _revealed = false;
  bool _copied = false;
  bool _savedChecked = false;
  bool _secureEnabled = false;
  Timer? _copyResetTimer;

  @override
  void dispose() {
    _copyResetTimer?.cancel();
    if (_secureEnabled) {
      unawaited(ScreenSecurity.setSecure(false));
    }
    super.dispose();
  }

  Future<void> _onShowPassphrase() async {
    if (!kIsWeb) {
      final verified = await _verifyLocalOwner(context, ref);
      if (!verified || !mounted) return;
      if (!_secureEnabled) {
        _secureEnabled = true;
        unawaited(ScreenSecurity.setSecure(true));
      }
    }
    setState(() => _revealed = true);
  }

  void _onCopy() {
    Clipboard.setData(ClipboardData(text: widget.mnemonic));
    setState(() => _copied = true);
    _copyResetTimer?.cancel();
    _copyResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _onDone() async {
    final userId = ref.read(authProvider).user?.id;
    if (userId != null && userId.isNotEmpty) {
      await KeyVaultService(ref.read(secureKeysProvider))
          .setPassphraseSavedByUser(userId, true);
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      child: AppPopup(
        title: widget.title,
        subtitle: widget.subtitle,
        showCloseButton: false,
        actions: [
          FilledButton(
            onPressed: _savedChecked ? _onDone : null,
            child: const Text('Done'),
          ),
        ],
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PassphraseBox(
                revealed: _revealed,
                passphrase: widget.mnemonic,
                copied: _copied,
                onShow: _onShowPassphrase,
                onCopy: _onCopy,
              ),
              const FlexiyoGap.v(FlexiyoSpacing.s12),
              InkWell(
                borderRadius: BorderRadius.circular(FlexiyoRadius.sm),
                onTap: () => setState(() => _savedChecked = !_savedChecked),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: FlexiyoSpacing.s4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: Checkbox(
                          value: _savedChecked,
                          onChanged: (v) =>
                              setState(() => _savedChecked = v ?? false),
                        ),
                      ),
                      const FlexiyoGap.h(FlexiyoSpacing.s10),
                      Expanded(
                        child: Text(
                          "I've saved my passphrase securely",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: FlexiyoText.sizeXs,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<bool> showLogoutCopyGate(BuildContext context, WidgetRef ref) async {
  final userId = ref.read(authProvider).user?.id;
  if (userId == null || userId.isEmpty) return true;

  if (!context.mounted) return false;

  return ConfirmPopup.show(
    context,
    title: 'Log out?',
    message: 'You will need to sign in again to use Flexiyo.',
    confirmLabel: 'Log out',
    cancelLabel: 'Cancel',
    destructive: true,
  );
}

Future<void> showHowToFindPassphraseModal(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'How to Find Your Key Vault Passphrase',
            style: Theme.of(ctx)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          const Text(
            'On a device where you are already logged in, open:\n'
            'Settings -> Flexiyo Accounts -> Key Vault -> Show Passphrase',
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border:
                  Border.all(color: Theme.of(ctx).colorScheme.outlineVariant),
            ),
            child: const Text(
              'Screenshot slot 1: Open Settings -> Flexiyo Accounts -> Key Vault',
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border:
                  Border.all(color: Theme.of(ctx).colorScheme.outlineVariant),
            ),
            child: const Text(
              'Screenshot slot 2: Tap Show Passphrase and copy',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    ),
  );
}

class InitializeVaultScreen extends ConsumerStatefulWidget {
  const InitializeVaultScreen({super.key});

  @override
  ConsumerState<InitializeVaultScreen> createState() =>
      _InitializeVaultScreenState();
}

class _InitializeVaultScreenState extends ConsumerState<InitializeVaultScreen> {
  final _confirmCtrl = TextEditingController();
  Bip39Service? _bip39;
  String? _mnemonic;
  bool _busy = false;
  bool _savedBackedUp = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    Bip39Service.loadFromAsset().then((svc) {
      if (!mounted) return;
      setState(() {
        _bip39 = svc;
        _mnemonic = svc.generateMnemonic();
      });
    }).catchError((_) {
      if (mounted) {
        setState(
          () => _error = 'Missing bundled assets/bip39_english.txt wordlist.',
        );
      }
    });
  }

  @override
  void dispose() {
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    final userId = ref.read(authProvider).user?.id;
    final mnemonic = _mnemonic;
    if (userId == null || userId.isEmpty || mnemonic == null) return;
    if (!_savedBackedUp) {
      setState(() => _error = 'Confirm that you have saved the passphrase.');
      return;
    }
    if (Bip39Service.normalizeMnemonic(_confirmCtrl.text) != mnemonic) {
      setState(() => _error = 'Confirmation passphrase does not match.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    final mk = KeyVaultCrypto.generateMasterKey();
    try {
      final vaultService = KeyVaultService(ref.read(secureKeysProvider));
      final blob = await KeyVaultCrypto.wrapMasterKey(
        userId: userId,
        masterKey: mk,
        mnemonic: mnemonic,
      );
      final identity = await KeyVaultCrypto.generateIdentityKey(
        userId: userId,
        masterKey: mk,
      );
      final vault = await vaultService.initializeVault(
        blob: blob,
        identityPublicKey: identity.identityPublicKey,
        privateKeyEnvelope: identity.privateKeyEnvelope,
      );
      await vaultService.storeMasterKey(mk, userId: userId);
      await vaultService.storePassphraseCache(
        userId: userId,
        mnemonic: mnemonic,
        vaultVersion: (vault['version'] as num?)?.toInt() ?? 1,
      );
      await vaultService.setPassphraseSavedByUser(userId, true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Key Vault created and unlocked.')),
        );
        Navigator.of(context).maybePop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = formatVaultError(
            e,
            fallback: 'Failed to create Key Vault. Please try again.',
          ),
        );
      }
    } finally {
      KeyVaultCrypto.zeroBytes(mk);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Set Up Key Vault',
        fallbackRoute: '/settings',
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Save this 12-word BIP-39 Key Vault Passphrase in a password manager. It unlocks your encrypted chats on new devices and inside Time Machine.',
          ),
          const SizedBox(height: 12),
          if (_mnemonic != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: SelectableText(
                  _mnemonic!,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          CheckboxListTile(
            value: _savedBackedUp,
            onChanged: (v) => setState(() => _savedBackedUp = v ?? false),
            title: const Text('I have saved my Key Vault Passphrase'),
          ),
          TextField(
            controller: _confirmCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Re-enter 12-word Key Vault Passphrase',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy || _bip39 == null ? null : _initialize,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Create Key Vault'),
          ),
        ],
      ),
    );
  }
}

class UnlockKeyVaultScreen extends ConsumerStatefulWidget {
  const UnlockKeyVaultScreen({super.key});

  @override
  ConsumerState<UnlockKeyVaultScreen> createState() =>
      _UnlockKeyVaultScreenState();
}

class _UnlockKeyVaultScreenState extends ConsumerState<UnlockKeyVaultScreen> {
  final _phraseCtrl = TextEditingController();
  Bip39Service? _bip39;
  List<String> _suggestions = const [];
  bool _busy = false;
  bool _noVaultFound = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    Bip39Service.loadFromAsset().then((svc) {
      if (mounted) setState(() => _bip39 = svc);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _phraseCtrl.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    final svc = _bip39;
    if (svc == null) return;
    final parts = value.split(RegExp(r'\s+'));
    final last = parts.isNotEmpty ? parts.last : '';
    setState(() => _suggestions = svc.suggestWords(last));
  }

  void _applySuggestion(String word) {
    final parts = _phraseCtrl.text.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) {
      _phraseCtrl.text = '$word ';
    } else {
      parts[parts.length - 1] = word;
      _phraseCtrl.text = '${parts.join(' ')} ';
    }
    _phraseCtrl.selection =
        TextSelection.collapsed(offset: _phraseCtrl.text.length);
    setState(() => _suggestions = const []);
  }

  Future<void> _unlock() async {
    final userId = ref.read(authProvider).user?.id;
    if (userId == null || userId.isEmpty) return;
    final normalized = Bip39Service.normalizeMnemonic(_phraseCtrl.text);
    if (_bip39 != null && !_bip39!.validateMnemonic(normalized)) {
      setState(
        () => _error = 'Invalid 12-word Key Vault Passphrase or checksum.',
      );
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _noVaultFound = false;
    });
    try {
      final vaultService = KeyVaultService(ref.read(secureKeysProvider));
      final vaultJson = await vaultService.getVault();
      if (vaultJson == null) {
        setState(() {
          _noVaultFound = true;
          _error = 'No Key Vault found on this account.';
        });
        return;
      }
      final blob = EncryptedVaultBlob.fromJson(vaultJson);
      final mk = await KeyVaultCrypto.unwrapMasterKey(
        userId: userId,
        mnemonic: normalized,
        blob: blob,
      );
      final version = (vaultJson['version'] as num?)?.toInt() ?? 1;
      final vaultId = vaultJson['vaultId'] as String?;
      if (vaultId == null || vaultId.isEmpty) {
        throw StateError('The active Key Vault did not include an ID.');
      }
      try {
        await vaultService.getIdentityKey(vaultId);
      } on DioException catch (error) {
        if (error.response?.statusCode != 404) rethrow;
        final identity = await KeyVaultCrypto.generateIdentityKey(
          userId: userId,
          masterKey: mk,
        );
        await vaultService.createIdentityKey(
          vaultId: vaultId,
          identityPublicKey: identity.identityPublicKey,
          privateKeyEnvelope: identity.privateKeyEnvelope,
        );
      }
      await vaultService.storeMasterKey(mk, userId: userId, vaultId: vaultId);
      await vaultService.storePassphraseCache(
        userId: userId,
        mnemonic: normalized,
        vaultVersion: version,
        vaultId: vaultId,
      );
      KeyVaultCrypto.zeroBytes(mk);
      ref
          .read(authProvider.notifier)
          .clearVaultUnlockRequired(primaryVaultId: vaultId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Key Vault unlocked on this device.')),
        );
        context.go('/');
      }
    } catch (_) {
      setState(
          () => _error = 'Unable to unlock Key Vault with that passphrase.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: FlexiyoAppBar(
        title: 'Unlock Key Vault',
        fallbackRoute: '/settings',
        actions: [
          IconButton(
            tooltip: 'How to find your Key Vault Passphrase',
            icon: const HugeIcon(icon: HugeIcons.strokeRoundedHelpCircle),
            onPressed: () => showHowToFindPassphraseModal(context),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Enter your Key Vault Passphrase to unlock your encrypted chats on this device.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phraseCtrl,
            maxLines: 3,
            onChanged: _onChanged,
            decoration: const InputDecoration(
              labelText: 'Key Vault Passphrase (12 words)',
              border: OutlineInputBorder(),
            ),
          ),
          if (_suggestions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final word in _suggestions)
                  ActionChip(
                    label: Text(word),
                    onPressed: () => _applySuggestion(word),
                  ),
              ],
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: _busy ? null : _unlock,
                  child: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Unlock Key Vault'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Builder(
              builder: (context) {
                return TextButton(
                  onPressed: !_busy
                      ? () async {
                          final recovered = await context
                              .push<bool>('/settings/vault/recover');
                          if (recovered == true && context.mounted) {
                            Navigator.of(context).maybePop(true);
                          }
                        }
                      : null,
                  child: const Text('Forgotten passphrase?'),
                );
              },
            ),
          ),
          if (_noVaultFound) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => showVaultWebUnavailablePopup(
                context,
                feature: 'Setting up Key Vault',
              ),
              child: const Text('Set Up Key Vault'),
            ),
          ],
        ],
      ),
    );
  }
}

String _formatVaultDate(dynamic rawSeconds) {
  final seconds = rawSeconds is num ? rawSeconds.toInt() : 0;
  if (seconds <= 0) return 'Unknown date';
  final dt = DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toLocal();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
}

String _formatVaultRetention(dynamic purgedAt) {
  final seconds = purgedAt is num ? purgedAt.toInt() : 0;
  final remaining =
      seconds + 15 * 86400 - DateTime.now().millisecondsSinceEpoch ~/ 1000;
  if (remaining <= 0) return 'Permanent deletion is due';
  final days = (remaining / 86400).ceil();
  final hours = (remaining % 86400 / 3600).ceil();
  return '$days days and $hours hours until permanent deletion';
}

class KeyVaultPassphraseScreen extends ConsumerStatefulWidget {
  const KeyVaultPassphraseScreen({super.key});

  @override
  ConsumerState<KeyVaultPassphraseScreen> createState() =>
      _KeyVaultPassphraseScreenState();
}

class _KeyVaultPassphraseScreenState
    extends ConsumerState<KeyVaultPassphraseScreen>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _passphraseCacheStale = false;
  bool _revealed = false;
  bool _copied = false;
  String? _cachedPhrase;
  String? _error;
  List<Map<String, dynamic>> _vaults = const [];
  final Set<String> _unlockedVaultIds = {};
  final Set<String> _revealedVaultIds = {};
  final Map<String, String> _cachedVaultPhrases = {};
  final Set<String> _missingKeychainVaultIds = {};
  String? _copiedVaultId;
  final Map<String, TextEditingController> _unlockControllers = {};
  final Set<String> _unlockBusyVaultIds = {};
  final Map<String, String?> _unlockErrors = {};
  Timer? _autoHideTimer;
  Timer? _copyResetTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(ScreenSecurity.setSecure(true));
    _loadStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoHideTimer?.cancel();
    _copyResetTimer?.cancel();
    unawaited(ScreenSecurity.setSecure(false));
    for (final ctrl in _unlockControllers.values) {
      ctrl.dispose();
    }
    _unlockControllers.clear();
    _cachedPhrase = null;
    _cachedVaultPhrases.clear();
    super.dispose();
  }

  void _hidePassphrase() {
    _autoHideTimer?.cancel();
    _autoHideTimer = null;
    if (!mounted) return;
    setState(() {
      _revealed = false;
      _cachedPhrase = null;
      _copied = false;
      _revealedVaultIds.clear();
      _cachedVaultPhrases.clear();
      _copiedVaultId = null;
    });
  }

  void _startAutoHideTimer() {
    _autoHideTimer?.cancel();
    _autoHideTimer = Timer(const Duration(minutes: 1), _hidePassphrase);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      if (_revealed && mounted) {
        _hidePassphrase();
      }
    }
  }

  Future<void> _loadStatus() async {
    if (ref.read(authProvider).user?.id == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final vaultService = KeyVaultService(ref.read(secureKeysProvider));
      final listRes = await vaultService.listVaults();
      final vaults =
          ((listRes['keyVaults'] ?? listRes['vaults']) as List<dynamic>? ??
                  const [])
              .cast<Map<String, dynamic>>();
      final serverUnlocked =
          ((listRes['unlockedVaultIds'] as List<dynamic>?) ?? const [])
              .map((e) => e.toString())
              .toSet();
      if (!mounted) return;
      setState(() {
        _vaults = vaults;
        _unlockedVaultIds
          ..clear()
          ..addAll(serverUnlocked);
        _passphraseCacheStale = false;
        _cachedVaultPhrases.clear();
        _missingKeychainVaultIds.clear();
        _revealed = false;
        _revealedVaultIds.clear();
        _cachedPhrase = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = formatVaultError(
          e,
          fallback: 'Could not load your Key Vault right now.',
        );
        _loading = false;
      });
    }
  }

  Map<String, dynamic>? get _activeVault {
    for (final vault in _vaults) {
      if (vault['purgedAt'] == null) return vault;
    }
    return null;
  }

  List<Map<String, dynamic>> get _purgedVaults =>
      _vaults.where((vault) => vault['purgedAt'] != null).take(2).toList();

  Future<void> _showPassphraseForVault(String vaultId,
      {bool isPrimary = false}) async {
    if (kIsWeb) {
      await showVaultWebUnavailablePopup(
        context,
        feature: 'Viewing or copying a passphrase',
      );
      return;
    }
    final userId = ref.read(authProvider).user?.id;
    if (userId == null || userId.isEmpty) return;
    final verified = await _verifyLocalOwner(context, ref);
    if (!verified || !mounted) return;

    final vaultService = KeyVaultService(ref.read(secureKeysProvider));
    final phrase = await vaultService.readCachedPassphrase(
      userId,
      vaultId: vaultId,
    );
    final stale =
        isPrimary ? await vaultService.isPassphraseCacheStale(userId) : false;
    if (!mounted) return;
    setState(() {
      if (phrase != null && phrase.isNotEmpty) {
        _cachedVaultPhrases[vaultId] = phrase;
        _missingKeychainVaultIds.remove(vaultId);
      } else {
        _missingKeychainVaultIds.add(vaultId);
      }
      _revealedVaultIds.add(vaultId);
      if (isPrimary) {
        _revealed = true;
        _copied = false;
        _passphraseCacheStale = stale || phrase == null || phrase.isEmpty;
        _cachedPhrase = phrase;
      }
    });
    _startAutoHideTimer();
  }

  Future<void> _unlockOlderVault(Map<String, dynamic> vault) async {
    final userId = ref.read(authProvider).user?.id;
    final vaultId = vault['vaultId'] as String?;
    if (userId == null ||
        userId.isEmpty ||
        vaultId == null ||
        vaultId.isEmpty) {
      return;
    }
    final ctrl =
        _unlockControllers.putIfAbsent(vaultId, TextEditingController.new);
    final phrase = Bip39Service.normalizeMnemonic(ctrl.text);
    if (phrase.isEmpty) {
      setState(() =>
          _unlockErrors[vaultId] = 'Enter the passphrase for this vault.');
      return;
    }
    setState(() {
      _unlockBusyVaultIds.add(vaultId);
      _unlockErrors[vaultId] = null;
    });
    try {
      final blob = EncryptedVaultBlob.fromJson(vault);
      final mk = await KeyVaultCrypto.unwrapMasterKey(
        userId: userId,
        mnemonic: phrase,
        blob: blob,
      );
      final vaultService = KeyVaultService(ref.read(secureKeysProvider));
      try {
        await vaultService.storeMasterKey(
          mk,
          userId: userId,
          vaultId: vaultId,
          isPrimary: false,
        );
        await vaultService.storePassphraseCache(
          userId: userId,
          mnemonic: phrase,
          vaultVersion: (vault['version'] as num?)?.toInt() ?? 1,
          vaultId: vaultId,
          isPrimary: false,
        );
      } finally {
        KeyVaultCrypto.zeroBytes(mk);
      }
      ctrl.clear();
      try {
        final updatedUnlocked =
            await vaultService.unlockVaultForSession(vaultId);
        if (mounted) {
          setState(() {
            _unlockedVaultIds
              ..clear()
              ..addAll(updatedUnlocked);
          });
        }
      } catch (_) {
        if (mounted) {
          setState(() => _unlockedVaultIds.add(vaultId));
        }
      }
      if (!mounted) return;
      setState(() {
        _cachedVaultPhrases[vaultId] = phrase;
        _missingKeychainVaultIds.remove(vaultId);
        _unlockErrors.remove(vaultId);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Older Key Vault unlocked on this device.')),
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _unlockErrors[vaultId] = "That passphrase doesn't match this vault.";
        });
      }
    } finally {
      if (mounted) {
        setState(() => _unlockBusyVaultIds.remove(vaultId));
      }
    }
  }

  Future<void> _showDeleteOlderVaultDialog(Map<String, dynamic> vault) async {
    if (kIsWeb) {
      await showVaultWebUnavailablePopup(
        context,
        feature: 'Deleting an older vault',
      );
      return;
    }
    final userId = ref.read(authProvider).user?.id;
    final vaultId = vault['vaultId'] as String?;
    if (userId == null ||
        userId.isEmpty ||
        vaultId == null ||
        vaultId.isEmpty) {
      return;
    }
    final dateLabel = _formatVaultDate(vault['createdAt']);
    final vaultService = KeyVaultService(ref.read(secureKeysProvider));
    var busy = false;
    String? dialogError;

    final deleted = await showAppPopup<bool>(
      context: context,
      barrierDismissible: false,
      maxWidth: 420,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AppPopup(
          title: 'Delete older Key Vault?',
          showCloseButton: false,
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: busy
                  ? null
                  : () async {
                      setModalState(() {
                        busy = true;
                        dialogError = null;
                      });
                      try {
                        await vaultService.deleteOlderVault(
                          vaultId: vaultId,
                        );
                        await vaultService.deleteVaultCache(
                          userId: userId,
                          vaultId: vaultId,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (_) {
                        setModalState(
                          () => dialogError =
                              'Could not verify code or delete this vault.',
                        );
                      } finally {
                        if (ctx.mounted) setModalState(() => busy = false);
                      }
                    },
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Delete'),
            ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'This permanently deletes your purged Key Vault created on $dateLabel. Messages that require it will no longer be readable.',
                  style: const TextStyle(height: 1.4),
                ),
                if (dialogError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    dialogError!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (deleted == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Older Key Vault removed.')),
      );
      _loadStatus();
    }
  }

  Future<void> _showChangePassphraseModal() async {
    if (kIsWeb) {
      await showVaultWebUnavailablePopup(
        context,
        feature: 'Changing a passphrase',
      );
      return;
    }
    final user = ref.read(authProvider).user;
    if (user == null || user.id.isEmpty) return;
    final verified = await _verifyLocalOwner(context, ref);
    if (!verified || !mounted) return;
    final vaultService = KeyVaultService(ref.read(secureKeysProvider));
    final vaultList = await vaultService.listVaults();
    final configuredEmails =
        (vaultList['emails'] as List<dynamic>?)?.whereType<Map>() ?? const [];
    final emailOptions = <({String target, String label})>[
      for (final rawEmail in configuredEmails)
        if ((rawEmail['email'] as String?)?.trim().isNotEmpty == true)
          (
            target: rawEmail['type'] == 'recovery' ? 'recovery' : 'primary',
            label: (rawEmail['email'] as String).trim(),
          ),
    ];
    var selectedTarget =
        emailOptions.isNotEmpty ? emailOptions.first.target : 'primary';
    final primaryVault = _activeVault;
    final primaryVaultId = primaryVault?['vaultId'] as String?;
    final currentPhraseProof = await vaultService.readCachedPassphrase(
      user.id,
      vaultId: primaryVaultId,
    );
    if (!mounted) return;

    final otpCtrl = TextEditingController();
    final otpFocus = FocusNode();
    var otpSent = false;
    var busy = false;
    String? modalError;

    final changed = await showAppPopup<bool>(
      context: context,
      barrierDismissible: false,
      maxWidth: 420,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AppPopup(
          title: 'Change Passphrase',
          showCloseButton: false,
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: busy || (emailOptions.isNotEmpty && !otpSent)
                  ? null
                  : () async {
                      final code = otpCtrl.text.trim();
                      if (emailOptions.isNotEmpty && code.length != 6) {
                        setModalState(
                          () => modalError =
                              'Enter the 6-digit code from your email.',
                        );
                        return;
                      }
                      setModalState(() {
                        busy = true;
                        modalError = null;
                      });
                      try {
                        final token = emailOptions.isEmpty
                            ? null
                            : await vaultService.verifyVaultOtp(
                                purpose: 'change',
                                code: code,
                              );
                        final existingVault = await vaultService.getVault();
                        if (existingVault == null) {
                          setModalState(() {
                            busy = false;
                            modalError = 'Key Vault not found.';
                          });
                          return;
                        }
                        Uint8List? mk;
                        if (currentPhraseProof != null &&
                            currentPhraseProof.isNotEmpty) {
                          mk = await KeyVaultCrypto.unwrapMasterKey(
                            userId: user.id,
                            mnemonic: currentPhraseProof,
                            blob: EncryptedVaultBlob.fromJson(existingVault),
                          );
                          await vaultService.storeMasterKey(
                            mk,
                            userId: user.id,
                            vaultId: (existingVault['vaultId'] as String?) ??
                                primaryVaultId,
                          );
                        }
                        mk ??= await vaultService.readMasterKey(
                          userId: user.id,
                          vaultId: primaryVaultId,
                        );
                        if (mk == null) {
                          setModalState(() {
                            busy = false;
                            modalError =
                                'Unlock your Key Vault on this device first.';
                          });
                          return;
                        }
                        final bip39 = await Bip39Service.loadFromAsset();
                        final newPhrase = bip39.generateMnemonic();
                        final blob = await KeyVaultCrypto.wrapMasterKey(
                          userId: user.id,
                          masterKey: mk,
                          mnemonic: newPhrase,
                        );
                        KeyVaultCrypto.zeroBytes(mk);
                        final expectedVersion =
                            (existingVault['version'] as num?)?.toInt() ?? 1;
                        final targetVaultId =
                            (existingVault['vaultId'] as String?) ??
                                primaryVaultId;
                        final updated = await vaultService.changePassphrase(
                          vaultId: targetVaultId,
                          expectedVersion: expectedVersion,
                          vaultOtpToken: token,
                          blob: blob,
                        );
                        await vaultService.storePassphraseCache(
                          userId: user.id,
                          mnemonic: newPhrase,
                          vaultVersion: (updated['version'] as num?)?.toInt() ??
                              (expectedVersion + 1),
                          vaultId: targetVaultId,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (_) {
                        setModalState(
                          () => modalError =
                              'Could not update your passphrase. Try again.',
                        );
                      } finally {
                        if (ctx.mounted) setModalState(() => busy = false);
                      }
                    },
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Change passphrase'),
            ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Your active Key Vault will be updated in place. Other logged-in devices will keep working.',
                  style: TextStyle(height: 1.4),
                ),
                const SizedBox(height: 12),
                if (emailOptions.isNotEmpty) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: selectedTarget,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Email',
                            border: OutlineInputBorder(),
                          ),
                          items: emailOptions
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
                                    setModalState(() => selectedTarget = val);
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
                                  await vaultService.sendVaultOtp(
                                    'change',
                                    emailTarget: selectedTarget,
                                  );
                                  setModalState(() => otpSent = true);
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    otpFocus.requestFocus();
                                  });
                                } catch (_) {
                                  setModalState(
                                    () => modalError =
                                        'Could not send a verification code.',
                                  );
                                } finally {
                                  if (ctx.mounted) {
                                    setModalState(() => busy = false);
                                  }
                                }
                              },
                        child: Text(otpSent ? 'Resend' : 'Send OTP'),
                      ),
                    ],
                  ),
                ],
                if (emailOptions.isNotEmpty && otpSent) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: otpCtrl,
                    focusNode: otpFocus,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: '6-digit email code',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                if (modalError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    modalError!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    otpCtrl.dispose();
    otpFocus.dispose();
    if (changed == true && mounted) {
      _hidePassphrase();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your passphrase has been updated.')),
      );
      _loadStatus();
    }
  }

  Widget _buildVaultCard(
      BuildContext context, Map<String, dynamic> vault, int index) {
    final cs = Theme.of(context).colorScheme;
    final vaultId = (vault['vaultId'] as String?) ?? 'vault_$index';
    final isPrimary = vault['purgedAt'] == null;
    final createdLabel = _formatVaultDate(vault['createdAt']);
    final cachedPhrase = _cachedVaultPhrases[vaultId] ??
        (isPrimary && !_passphraseCacheStale ? _cachedPhrase : null);
    final isUnlockedInSession =
        isPrimary || _unlockedVaultIds.contains(vaultId);
    final isMissingKeychain = _missingKeychainVaultIds.contains(vaultId);
    final hasCachedPhrase = cachedPhrase != null && cachedPhrase.isNotEmpty;
    final showPassphraseBox = isPrimary
        ? !isMissingKeychain
        : (isUnlockedInSession && !isMissingKeychain);
    final isRevealed =
        _revealedVaultIds.contains(vaultId) || (isPrimary && _revealed);
    final isCopied = _copiedVaultId == vaultId || (isPrimary && _copied);
    final unlockCtrl = _unlockControllers.putIfAbsent(
      vaultId,
      TextEditingController.new,
    );
    final isUnlocking = _unlockBusyVaultIds.contains(vaultId);
    final unlockError = _unlockErrors[vaultId];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (isPrimary) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Active Key Vault',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Purged Key Vault',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                Text(
                  createdLabel,
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (!isPrimary)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _formatVaultRetention(vault['purgedAt']),
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            if (showPassphraseBox) ...[
              _PassphraseBox(
                revealed: isRevealed,
                passphrase: cachedPhrase,
                copied: isCopied,
                onShow: () => _showPassphraseForVault(
                  vaultId,
                  isPrimary: isPrimary,
                ),
                onCopy: () {
                  if (!hasCachedPhrase) return;
                  Clipboard.setData(ClipboardData(text: cachedPhrase));
                  setState(() {
                    _copiedVaultId = vaultId;
                    if (isPrimary) _copied = true;
                  });
                  _copyResetTimer?.cancel();
                  _copyResetTimer = Timer(
                    const Duration(seconds: 2),
                    () {
                      if (mounted) {
                        setState(() {
                          if (_copiedVaultId == vaultId) {
                            _copiedVaultId = null;
                          }
                          if (isPrimary) _copied = false;
                        });
                      }
                    },
                  );
                },
              ),
            ] else if (isPrimary) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Your passphrase is not saved on this device. Use Change passphrase to rotate it.',
                  style: TextStyle(fontSize: 13, height: 1.4),
                ),
              ),
            ] else ...[
              TextField(
                controller: unlockCtrl,
                enabled: !isUnlocking,
                decoration: InputDecoration(
                  labelText: 'Enter passphrase',
                  border: const OutlineInputBorder(),
                  errorText: unlockError,
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (isPrimary)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _showChangePassphraseModal,
                  child: const Text('Change passphrase'),
                ),
              )
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: cs.error,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: isUnlocking
                        ? null
                        : () => _showDeleteOlderVaultDialog(vault),
                    child: const Text('Delete permanently'),
                  ),
                  if (!isUnlockedInSession)
                    FilledButton(
                      onPressed:
                          isUnlocking ? null : () => _unlockOlderVault(vault),
                      child: isUnlocking
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Unlock'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Key Vault',
        fallbackRoute: '/settings/accounts',
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (kIsWeb)
                  Card(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    margin: const EdgeInsets.only(bottom: 12),
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(_vaultWebStorageWarning),
                    ),
                  ),
                const Text(
                  'Keep your passphrase safe and never share it. You can keep 1 active vault and up to 2 older vaults for past messages.',
                  style: TextStyle(height: 1.4),
                ),
                const SizedBox(height: 16),
                if (_activeVault == null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'No Key Vault is set up on this account yet.',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: () => showVaultWebUnavailablePopup(
                              context,
                              feature: 'Setting up Key Vault',
                            ),
                            child: const Text('Set up Key Vault'),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  _buildVaultCard(context, _activeVault!, 0),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                const Text(
                  'Purged key vaults',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  'Purged vaults are decrypt only and permanently deleted after 15 days.',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                if (_purgedVaults.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No purged key vaults. Two slots are available.',
                        style: TextStyle(
                          fontSize: 13,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                else
                  for (var i = 0; i < _purgedVaults.length; i += 1)
                    _buildVaultCard(context, _purgedVaults[i], i + 1),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _loading ? null : _loadStatus,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}

class ChangePassphraseScreen extends ConsumerStatefulWidget {
  const ChangePassphraseScreen({super.key});

  @override
  ConsumerState<ChangePassphraseScreen> createState() =>
      _ChangePassphraseScreenState();
}

class _ChangePassphraseScreenState
    extends ConsumerState<ChangePassphraseScreen> {
  final _otpCtrl = TextEditingController();
  final _currentPhraseCtrl = TextEditingController();
  Bip39Service? _bip39;
  String? _otpToken;
  bool _otpSent = false;
  bool _stale = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    Bip39Service.loadFromAsset().then((svc) {
      if (mounted) setState(() => _bip39 = svc);
    }).catchError((_) {});
    final userId = ref.read(authProvider).user?.id;
    if (userId != null && userId.isNotEmpty) {
      KeyVaultService(ref.read(secureKeysProvider))
          .isPassphraseCacheStale(userId)
          .then((stale) {
        if (mounted) setState(() => _stale = stale);
      });
    }
  }

  @override
  void dispose() {
    _otpCtrl.dispose();
    _currentPhraseCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendOtp() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await KeyVaultService(ref.read(secureKeysProvider))
          .sendVaultOtp('change');
      if (mounted) setState(() => _otpSent = true);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = formatVaultError(
            e,
            fallback: 'Failed to send verification code. Please try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyOtp() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await KeyVaultService(ref.read(secureKeysProvider))
          .verifyVaultOtp(purpose: 'change', code: _otpCtrl.text);
      if (mounted) setState(() => _otpToken = token);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = formatVaultError(
            e,
            fallback: 'Invalid or expired verification code.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rotate() async {
    final userId = ref.read(authProvider).user?.id;
    final otpToken = _otpToken;
    final bip39 = _bip39;
    if (userId == null || otpToken == null || bip39 == null) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    final vaultService = KeyVaultService(ref.read(secureKeysProvider));
    var mk = await vaultService.readMasterKey(userId: userId);
    try {
      final currentVault = await vaultService.getVault();
      if (currentVault == null) {
        setState(() => _error = 'No Key Vault found on this account.');
        return;
      }
      if (!_stale) {
        final normalized =
            Bip39Service.normalizeMnemonic(_currentPhraseCtrl.text);
        final blob = EncryptedVaultBlob.fromJson(currentVault);
        mk = await KeyVaultCrypto.unwrapMasterKey(
          userId: userId,
          mnemonic: normalized,
          blob: blob,
        );
      } else if (mk == null) {
        setState(() => _error = 'Unlock your Key Vault first.');
        return;
      }

      final newMnemonic = bip39.generateMnemonic();
      final newBlob = await KeyVaultCrypto.wrapMasterKey(
        userId: userId,
        masterKey: mk,
        mnemonic: newMnemonic,
      );
      final expectedVersion = (currentVault['version'] as num).toInt();
      final updated = await vaultService.changePassphrase(
        expectedVersion: expectedVersion,
        vaultOtpToken: otpToken,
        blob: newBlob,
      );
      await vaultService.storePassphraseCache(
        userId: userId,
        mnemonic: newMnemonic,
        vaultVersion:
            (updated['version'] as num?)?.toInt() ?? expectedVersion + 1,
      );
      if (mounted) {
        await showNewPassphraseModal(context, mnemonic: newMnemonic);
        if (mounted) Navigator.of(context).maybePop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = formatVaultError(
            e,
            fallback: 'Failed to change passphrase. Please try again.',
          ),
        );
      }
    } finally {
      if (mk != null) KeyVaultCrypto.zeroBytes(mk);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Reset Key Vault Passphrase',
        fallbackRoute: '/settings/vault/passphrase',
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Step 1: Verify your email with a 6-digit OTP code. Changing your Key Vault Passphrase keeps all chats and other logged-in devices intact.',
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton(
                onPressed: _busy ? null : _sendOtp,
                child: Text(_otpSent ? 'Resend OTP' : 'Send OTP'),
              ),
              const SizedBox(width: 12),
              if (_otpToken != null) const Chip(label: Text('Verified')),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _otpCtrl,
            enabled: _otpSent && _otpToken == null,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '6-digit Email OTP',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          if (_otpToken == null)
            FilledButton(
              onPressed: _busy || !_otpSent ? null : _verifyOtp,
              child: const Text('Verify Code'),
            ),
          if (_otpToken != null) ...[
            const SizedBox(height: 18),
            if (!_stale)
              TextField(
                controller: _currentPhraseCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Step 2: Enter current Key Vault Passphrase',
                  border: OutlineInputBorder(),
                ),
              )
            else
              const Text(
                'Your Key Vault is unlocked on this device. Tap below to generate a new 12-word passphrase.',
              ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _busy || _bip39 == null ? null : _rotate,
              child: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Generate & Save New Passphrase'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }
}

class RecoverOrResetVaultScreen extends ConsumerStatefulWidget {
  const RecoverOrResetVaultScreen({super.key});

  @override
  ConsumerState<RecoverOrResetVaultScreen> createState() =>
      _RecoverOrResetVaultScreenState();
}

class _RecoverOrResetVaultScreenState
    extends ConsumerState<RecoverOrResetVaultScreen> {
  final _recoverOtpCtrl = TextEditingController();
  final _recoveryPasswordCtrl = TextEditingController();
  String _selectedEmailTarget = 'primary';
  bool _loading = true;
  String? _loadError;
  List<Map<String, dynamic>> _devices = const [];
  List<Map<String, dynamic>> _emails = const [];
  bool _recoverOtpSent = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _recoverOtpCtrl.dispose();
    _recoveryPasswordCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final vaultService = KeyVaultService(ref.read(secureKeysProvider));
      final devices = await vaultService.listOtherDevices();
      final vault = await vaultService.listVaults();
      final emails = (vault['emails'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .toList() ??
          const <Map<String, dynamic>>[];
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _emails = emails;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = formatVaultError(
          e,
          fallback: 'Could not load recovery options. Please try again.',
        );
        _loading = false;
      });
    }
  }

  Future<void> _recoverWithEmailOtp() async {
    final userId = ref.read(authProvider).user?.id;
    if (userId == null || userId.isEmpty) return;
    final password = _recoveryPasswordCtrl.text;
    final code = _recoverOtpCtrl.text.trim();
    if (password.isEmpty || code.length != 6) {
      setState(() => _error = 'Enter the 6-digit code from your email.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    Uint8List? mk;
    Uint8List? pepper;
    try {
      final bip39 = await Bip39Service.loadFromAsset();
      final newMnemonic = bip39.generateMnemonic();
      final vaultService = KeyVaultService(ref.read(secureKeysProvider));
      final otpToken = await vaultService.verifyVaultOtp(
        purpose: 'recover',
        code: code,
      );
      final recovery = await vaultService.unlockRecovery(
        vaultOtpToken: otpToken,
        password: password,
      );
      pepper = KeyVaultCrypto.decodeBase64Url(
        recovery['perUserPepper'] as String,
      );
      mk = await KeyVaultCrypto.unwrapMasterKeyFromRecovery(
        userId: userId,
        password: password,
        perUserPepper: pepper,
        recoveryBlob: recovery['recoveryBlob'] as String,
        recoverySalt: recovery['recoverySalt'] as String,
        recoveryKdfAlgo: recovery['recoveryKdfAlgo'] as String,
        recoveryKdfParams:
            recovery['recoveryKdfParams'] as Map<String, dynamic>? ?? const {},
      );
      final blob = await KeyVaultCrypto.wrapMasterKey(
        userId: userId,
        masterKey: mk,
        mnemonic: newMnemonic,
      );
      final updated = await vaultService.recoverPassphrase(
        recoveryTicket: recovery['recoveryTicket'] as String,
        expectedVersion: (recovery['vaultVersion'] as num).toInt(),
        blob: blob,
      );
      final newVaultId =
          updated['vaultId'] as String? ?? recovery['vaultId'] as String?;
      await vaultService.storeMasterKey(
        mk,
        userId: userId,
        vaultId: newVaultId,
      );
      await vaultService.storePassphraseCache(
        userId: userId,
        mnemonic: newMnemonic,
        vaultVersion: (updated['version'] as num?)?.toInt() ?? 1,
        vaultId: newVaultId,
      );
      ref
          .read(authProvider.notifier)
          .clearVaultUnlockRequired(primaryVaultId: newVaultId);
      if (mounted) {
        await showNewPassphraseModal(context, mnemonic: newMnemonic);
        if (mounted) context.go('/inbox');
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = formatVaultError(
            e,
            fallback: 'Recovery failed. Please try again.',
          ),
        );
      }
    } finally {
      if (mk != null) KeyVaultCrypto.zeroBytes(mk);
      if (pepper != null) KeyVaultCrypto.zeroBytes(pepper);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Recover or Reset Key Vault',
        fallbackRoute: '/settings/vault/unlock',
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_loadError!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_devices.isNotEmpty) ...[
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Other Logged-In Devices',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Copy your passphrase under Settings -> Flexiyo Accounts -> Key Vault -> Show Passphrase.',
                              ),
                              const SizedBox(height: 8),
                              for (final d in _devices)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: const HugeIcon(
                                    icon: HugeIcons.strokeRoundedSmartPhone01,
                                  ),
                                  title: Text(
                                    (d['deviceName'] as String?) ??
                                        'Logged-in device',
                                  ),
                                  subtitle: Text(
                                    (d['platform'] as String?) ?? 'unknown',
                                  ),
                                ),
                              const SizedBox(height: 8),
                              FilledButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('Back & Enter Passphrase'),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_emails.isNotEmpty) ...[
                      Builder(
                        builder: (context) {
                          final emailOptions =
                              <({String target, String label})>[
                            for (final email in _emails)
                              if ((email['email'] as String?)
                                      ?.trim()
                                      .isNotEmpty ==
                                  true)
                                (
                                  target: email['type'] == 'recovery'
                                      ? 'recovery'
                                      : 'primary',
                                  label: (email['email'] as String).trim(),
                                ),
                          ];
                          if (emailOptions.isNotEmpty &&
                              !emailOptions.any(
                                (o) => o.target == _selectedEmailTarget,
                              )) {
                            _selectedEmailTarget = emailOptions.first.target;
                          }
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const Text(
                                    'Recover forgotten passphrase',
                                    style:
                                        TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'Verify your email and login password to replace the passphrase wrapper without changing your Key Vault or chat keys.',
                                  ),
                                  const SizedBox(height: 10),
                                  if (emailOptions.isNotEmpty) ...[
                                    Row(
                                      children: [
                                        Expanded(
                                          child:
                                              DropdownButtonFormField<String>(
                                            initialValue: _selectedEmailTarget,
                                            isExpanded: true,
                                            decoration: const InputDecoration(
                                              labelText: 'Email',
                                              border: OutlineInputBorder(),
                                            ),
                                            items: emailOptions
                                                .map(
                                                  (opt) =>
                                                      DropdownMenuItem<String>(
                                                    value: opt.target,
                                                    child: Text(
                                                      opt.label,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                )
                                                .toList(),
                                            onChanged: _busy
                                                ? null
                                                : (val) {
                                                    if (val != null) {
                                                      setState(
                                                        () =>
                                                            _selectedEmailTarget =
                                                                val,
                                                      );
                                                    }
                                                  },
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        TextButton(
                                          style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                            ),
                                          ),
                                          onPressed: _busy
                                              ? null
                                              : () async {
                                                  setState(() {
                                                    _busy = true;
                                                    _error = null;
                                                  });
                                                  try {
                                                    await KeyVaultService(
                                                      ref.read(
                                                        secureKeysProvider,
                                                      ),
                                                    ).sendVaultOtp(
                                                      'recover',
                                                      emailTarget:
                                                          _selectedEmailTarget,
                                                    );
                                                    if (mounted) {
                                                      setState(
                                                        () => _recoverOtpSent =
                                                            true,
                                                      );
                                                    }
                                                  } catch (e) {
                                                    if (mounted) {
                                                      setState(
                                                        () => _error =
                                                            formatVaultError(
                                                          e,
                                                          fallback:
                                                              'Failed to send verification code. Please try again.',
                                                        ),
                                                      );
                                                    }
                                                  } finally {
                                                    if (mounted) {
                                                      setState(
                                                        () => _busy = false,
                                                      );
                                                    }
                                                  }
                                                },
                                          child: Text(
                                            _recoverOtpSent
                                                ? 'Resend'
                                                : 'Send OTP',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: _recoveryPasswordCtrl,
                                    obscureText: true,
                                    enabled: !_busy,
                                    decoration: const InputDecoration(
                                      labelText: 'Login password',
                                      border: OutlineInputBorder(),
                                    ),
                                  ),
                                  if (_recoverOtpSent) ...[
                                    const SizedBox(height: 8),
                                    TextField(
                                      controller: _recoverOtpCtrl,
                                      keyboardType: TextInputType.number,
                                      maxLength: 6,
                                      decoration: const InputDecoration(
                                        labelText: '6-digit Email OTP',
                                        counterText: '',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  FilledButton(
                                    onPressed: _busy ||
                                            !_recoverOtpSent ||
                                            emailOptions.isEmpty
                                        ? null
                                        : _recoverWithEmailOtp,
                                    child: const Text('Recover passphrase'),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
    );
  }
}
