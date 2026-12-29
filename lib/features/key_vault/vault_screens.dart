import 'dart:async';

import 'package:flexiyo/core/screen_security.dart';
import 'package:flexiyo/features/key_vault/bip39_service.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/providers/app_lock_provider.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/app_lock_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/auth/password_visibility_toggle.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

typedef UnlockVaultScreen = SetupKeyVaultScreen;

Future<bool> showNewPassphraseModal(
  BuildContext context, {
  required String mnemonic,
  String title = 'Save Your New Key Vault Passphrase',
}) async {
  var savedChecked = false;
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Tip: Save this in your password manager. Do not share it with anyone.',
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        mnemonic,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: mnemonic));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Key Vault Passphrase copied.'),
                              ),
                            );
                          },
                          icon: const HugeIcon(
                            icon: HugeIcons.strokeRoundedCopy01,
                            size: 18,
                          ),
                          label: const Text('Copy'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: savedChecked,
                  onChanged: (v) => setState(() => savedChecked = v ?? false),
                  title: const Text(
                    'I have saved this passphrase somewhere safe',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed:
                  savedChecked ? () => Navigator.of(dialogContext).pop(true) : null,
              child: const Text('Confirm'),
            ),
          ],
        ),
      ),
    ),
  );
  return result == true;
}

Future<bool> showLogoutCopyGate(BuildContext context, WidgetRef ref) async {
  final userId = ref.read(authProvider).user?.id;
  if (userId == null || userId.isEmpty) return true;

  final vaultService = KeyVaultService(ref.read(secureKeysProvider));
  Map<String, dynamic>? vault;
  try {
    vault = await vaultService.getVault();
  } catch (_) {
    return true;
  }
  if (vault == null) return true;

  final recoveryOn = vault['serverRecoveryEnabled'] != false;
  if (recoveryOn) return true;
  if (!context.mounted) return false;

  final proceed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Log out?'),
      content: const Text(
        'Server Recovery is off. Back up your passphrase before logging out.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
            foregroundColor: Theme.of(dialogContext).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Log out'),
        ),
      ],
    ),
  );
  return proceed == true;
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
              border: Border.all(color: Theme.of(ctx).colorScheme.outlineVariant),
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
              border: Border.all(color: Theme.of(ctx).colorScheme.outlineVariant),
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
      final vault = await vaultService.initializeVault(blob: blob);
      await vaultService.storeMasterKey(mk, userId: userId);
      await vaultService.storePassphraseCache(
        userId: userId,
        mnemonic: mnemonic,
        vaultVersion: (vault['version'] as num?)?.toInt() ?? 1,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Key Vault created and unlocked.')),
        );
        Navigator.of(context).maybePop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Failed to create Key Vault: $e');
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

class SetupKeyVaultScreen extends ConsumerStatefulWidget {
  const SetupKeyVaultScreen({super.key});

  @override
  ConsumerState<SetupKeyVaultScreen> createState() =>
      _SetupKeyVaultScreenState();
}

class _SetupKeyVaultScreenState extends ConsumerState<SetupKeyVaultScreen> {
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
      await vaultService.storeMasterKey(mk, userId: userId);
      await vaultService.storePassphraseCache(
        userId: userId,
        mnemonic: normalized,
        vaultVersion: version,
      );
      KeyVaultCrypto.zeroBytes(mk);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Key Vault unlocked on this device.')),
        );
        Navigator.of(context).maybePop(true);
      }
    } catch (_) {
      setState(() => _error = 'Unable to unlock Key Vault with that passphrase.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: FlexiyoAppBar(
        title: 'Setup Key Vault',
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
          FilledButton(
            onPressed: _busy ? null : _unlock,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Unlock Key Vault'),
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: () => context.push('/settings/vault/recover'),
              child: const Text('Forgot Passphrase?'),
            ),
          ),
          if (_noVaultFound) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () async {
                final created =
                    await context.push<bool>('/settings/vault/setup');
                if (created == true && context.mounted) {
                  Navigator.of(context).maybePop(true);
                }
              },
              child: const Text('Set Up Key Vault'),
            ),
          ],
        ],
      ),
    );
  }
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
  bool _initializing = false;
  bool _hasVault = false;
  bool _serverRecoveryEnabled = true;
  bool _passphraseCacheStale = false;
  bool _revealed = false;
  bool _copied = false;
  String? _cachedPhrase;
  String? _error;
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
    _cachedPhrase = null;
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
    final userId = ref.read(authProvider).user?.id;
    if (userId == null || userId.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final vaultService = KeyVaultService(ref.read(secureKeysProvider));
      var vault = await vaultService.getVault();
      if (vault == null) {
        if (_initializing) return;
        _initializing = true;
        try {
          vault = await _autoInitializeVault(vaultService, userId);
        } finally {
          _initializing = false;
        }
      }
      final stale = await vaultService.isPassphraseCacheStale(userId);
      if (!mounted) return;
      setState(() {
        _hasVault = vault != null;
        _serverRecoveryEnabled =
            vault == null ? true : vault['serverRecoveryEnabled'] != false;
        _passphraseCacheStale = stale;
        _revealed = false;
        _cachedPhrase = null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load Key Vault.';
        _loading = false;
      });
    }
  }

  Future<Map<String, dynamic>?> _autoInitializeVault(
    KeyVaultService vaultService,
    String userId,
  ) async {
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
        created = await vaultService.initializeVault(blob: blob);
      } catch (_) {
        // Re fetch if another device or retry created the vault concurrently.
        final existing = await vaultService.getVault();
        if (existing != null) return existing;
        rethrow;
      }
      await vaultService.storeMasterKey(mk, userId: userId);
      await vaultService.storePassphraseCache(
        userId: userId,
        mnemonic: mnemonic,
        vaultVersion: (created['version'] as num?)?.toInt() ?? 1,
      );
      return created;
    } finally {
      KeyVaultCrypto.zeroBytes(mk);
    }
  }

  Future<bool> _verifyLocalOwner() async {
    final lock = ref.read(appLockProvider);
    final notifier = ref.read(appLockProvider.notifier);
    if (lock.mode == AppLockMode.pin) {
      final pinCtrl = TextEditingController();
      var obscurePin = true;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Enter App Lock PIN'),
            content: TextField(
              controller: pinCtrl,
              obscureText: obscurePin,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'PIN',
                border: const OutlineInputBorder(),
                suffixIcon: PasswordVisibilityToggle(
                  obscure: obscurePin,
                  onPressed: () =>
                      setDialogState(() => obscurePin = !obscurePin),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  final verified =
                      await notifier.verifyPin(pinCtrl.text.trim());
                  if (ctx.mounted) Navigator.of(ctx).pop(verified);
                },
                child: const Text('Verify'),
              ),
            ],
          ),
        ),
      );
      pinCtrl.dispose();
      return ok == true;
    }

    return notifier.authenticateSystem(reason: 'Verify identity for Key Vault');
  }

  Future<void> _showPassphrase() async {
    final userId = ref.read(authProvider).user?.id;
    if (userId == null || userId.isEmpty) return;
    final verified = await _verifyLocalOwner();
    if (!verified || !mounted) return;

    final vaultService = KeyVaultService(ref.read(secureKeysProvider));
    final phrase = await vaultService.readCachedPassphrase(userId);
    final stale = await vaultService.isPassphraseCacheStale(userId);
    if (!mounted) return;
    setState(() {
      _revealed = true;
      _copied = false;
      _passphraseCacheStale = stale || phrase == null || phrase.isEmpty;
      _cachedPhrase = phrase;
    });
    _startAutoHideTimer();
  }

  Future<void> _toggleServerRecovery(bool enable) async {
    final userId = ref.read(authProvider).user?.id;
    if (userId == null || userId.isEmpty) return;
    final verified = await _verifyLocalOwner();
    if (!verified || !mounted) return;
    final vaultService = KeyVaultService(ref.read(secureKeysProvider));

    if (!enable) {
      await _showDisableRecoveryDialog(vaultService);
    } else {
      await _showEnableRecoveryDialog(vaultService, userId);
    }
  }

  Future<void> _showChangePassphraseModal() async {
    final user = ref.read(authProvider).user;
    if (user == null || user.id.isEmpty) return;
    final vaultService = KeyVaultService(ref.read(secureKeysProvider));
    final emailOptions = <String>[
      if (user.email != null && user.email!.trim().isNotEmpty)
        user.email!.trim(),
    ];
    var selectedEmail = emailOptions.isNotEmpty ? emailOptions.first : '';
    final otpCtrl = TextEditingController();
    final otpFocus = FocusNode();
    var otpSent = false;
    var busy = false;
    String? modalError;

    final changed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Verify your email'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (emailOptions.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: selectedEmail,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Email',
                          border: OutlineInputBorder(),
                        ),
                        items: emailOptions
                            .map(
                              (e) => DropdownMenuItem<String>(
                                value: e,
                                child: Text(e, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: busy
                            ? null
                            : (value) {
                                if (value != null) {
                                  setModalState(() => selectedEmail = value);
                                }
                              },
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () async {
                              setModalState(() {
                                busy = true;
                                modalError = null;
                              });
                              try {
                                await vaultService.sendVaultOtp('change');
                                setModalState(() => otpSent = true);
                                WidgetsBinding.instance
                                    .addPostFrameCallback((_) {
                                  otpFocus.requestFocus();
                                });
                              } catch (e) {
                                setModalState(
                                  () => modalError = 'Could not send OTP',
                                );
                              } finally {
                                setModalState(() => busy = false);
                              }
                            },
                      child: Text(otpSent ? 'Resend OTP' : 'Send OTP'),
                    ),
                  ],
                )
              else
                const Text('Add an email address in Flexiyo Accounts first.'),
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
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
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
                        final token = await vaultService.verifyVaultOtp(
                          purpose: 'change',
                          code: otpCtrl.text.trim(),
                        );
                        final mk =
                            await vaultService.readMasterKey(userId: user.id);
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
                        final existingVault = await vaultService.getVault();
                        final expectedVersion =
                            (existingVault?['version'] as num?)?.toInt() ?? 1;
                        final updated = await vaultService.changePassphrase(
                          expectedVersion: expectedVersion,
                          vaultOtpToken: token,
                          blob: blob,
                        );
                        await vaultService.storePassphraseCache(
                          userId: user.id,
                          mnemonic: newPhrase,
                          vaultVersion: (updated['version'] as num?)?.toInt() ??
                              (expectedVersion + 1),
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        setModalState(
                          () => modalError = 'Could not change passphrase: $e',
                        );
                      } finally {
                        setModalState(() => busy = false);
                      }
                    },
              child: const Text('Verify'),
            ),
          ],
        ),
      ),
    );
    otpCtrl.dispose();
    otpFocus.dispose();
    if (changed == true && mounted) {
      _hidePassphrase();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your passphrase has been changed')),
      );
      _loadStatus();
    }
  }

  Future<void> _showDisableRecoveryDialog(KeyVaultService vaultService) async {
    final otpCtrl = TextEditingController();
    var consentChecked = false;
    var otpSent = false;
    String? dialogError;
    var busy = false;

    final changed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Enable Strict E2EE Mode'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Turning off Server Recovery removes the server recovery wrapper. Only your passphrase or a logged-in device can unlock chats.',
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: consentChecked,
                  onChanged: (v) =>
                      setModalState(() => consentChecked = v ?? false),
                  title: const Text(
                    'I understand Flexiyo cannot recover my chats if I lose my passphrase and all logged-in devices.',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: busy
                      ? null
                      : () async {
                          setModalState(() {
                            busy = true;
                            dialogError = null;
                          });
                          try {
                            await vaultService.sendVaultOtp('toggle_recovery');
                            setModalState(() => otpSent = true);
                          } catch (e) {
                            setModalState(
                              () => dialogError = 'Failed to send code: $e',
                            );
                          } finally {
                            setModalState(() => busy = false);
                          }
                        },
                  child: Text(otpSent ? 'Resend Email OTP' : 'Send Email OTP'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: otpCtrl,
                  enabled: otpSent,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '6-digit Email OTP',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (dialogError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    dialogError!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: busy || !consentChecked || !otpSent
                  ? null
                  : () async {
                      setModalState(() {
                        busy = true;
                        dialogError = null;
                      });
                      try {
                        final token = await vaultService.verifyVaultOtp(
                          purpose: 'toggle_recovery',
                          code: otpCtrl.text,
                        );
                        await vaultService.disableRecovery(
                          vaultOtpToken: token,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        setModalState(
                          () => dialogError = 'Could not disable recovery: $e',
                        );
                      } finally {
                        setModalState(() => busy = false);
                      }
                    },
              child: const Text('Enable Strict E2EE'),
            ),
          ],
        ),
      ),
    );
    otpCtrl.dispose();
    if (changed == true && mounted) {
      _loadStatus();
    }
  }

  Future<void> _showEnableRecoveryDialog(
    KeyVaultService vaultService,
    String userId,
  ) async {
    final passCtrl = TextEditingController();
    final otpCtrl = TextEditingController();
    var otpSent = false;
    var busy = false;
    var obscurePass = true;
    String? dialogError;

    final changed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Turn On Server Recovery'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Enter your login password and Email OTP to turn on Server Recovery.',
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: passCtrl,
                  obscureText: obscurePass,
                  decoration: InputDecoration(
                    labelText: 'Login password',
                    border: const OutlineInputBorder(),
                    suffixIcon: PasswordVisibilityToggle(
                      obscure: obscurePass,
                      onPressed: () =>
                          setModalState(() => obscurePass = !obscurePass),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: busy
                      ? null
                      : () async {
                          setModalState(() {
                            busy = true;
                            dialogError = null;
                          });
                          try {
                            await vaultService.sendVaultOtp('toggle_recovery');
                            setModalState(() => otpSent = true);
                          } catch (e) {
                            setModalState(
                              () => dialogError = 'Failed to send code: $e',
                            );
                          } finally {
                            setModalState(() => busy = false);
                          }
                        },
                  child: Text(otpSent ? 'Resend Email OTP' : 'Send Email OTP'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: otpCtrl,
                  enabled: otpSent,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '6-digit Email OTP',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (dialogError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    dialogError!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: busy || !otpSent
                  ? null
                  : () async {
                      setModalState(() {
                        busy = true;
                        dialogError = null;
                      });
                      final mk = await vaultService.readMasterKey(userId: userId);
                      if (mk == null) {
                        setModalState(() {
                          busy = false;
                          dialogError =
                              'Unlock your Key Vault on this device first.';
                        });
                        return;
                      }
                      try {
                        final otpToken = await vaultService.verifyVaultOtp(
                          purpose: 'toggle_recovery',
                          code: otpCtrl.text,
                        );
                        final prepared = await vaultService.prepareRecovery(
                          vaultOtpToken: otpToken,
                        );
                        final pepper = KeyVaultCrypto.decodeBase64Url(
                          prepared['perUserPepper'] as String,
                        );
                        final ticket = prepared['pepperTicket'] as String;
                        final recoveryBlob =
                            await KeyVaultCrypto.wrapMasterKeyForRecovery(
                          userId: userId,
                          masterKey: mk,
                          password: passCtrl.text,
                          perUserPepper: pepper,
                        );
                        KeyVaultCrypto.zeroBytes(pepper);
                        await vaultService.commitRecovery(
                          pepperTicket: ticket,
                          recoveryBlob: recoveryBlob,
                          password: passCtrl.text,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        setModalState(
                          () => dialogError = 'Could not enable recovery: $e',
                        );
                      } finally {
                        KeyVaultCrypto.zeroBytes(mk);
                        setModalState(() => busy = false);
                      }
                    },
              child: const Text('Enable Recovery'),
            ),
          ],
        ),
      ),
    );
    passCtrl.dispose();
    otpCtrl.dispose();
    if (changed == true && mounted) {
      _loadStatus();
    }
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
                      child: Text(
                        'Web device note: browser storage does not have hardware-backed Android Keystore or iOS Keychain protection.',
                      ),
                    ),
                  ),
                const Text(
                  'Save this safely and never share it.',
                ),
                const SizedBox(height: 16),
                if (!_hasVault)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'No Key Vault is initialized on this account yet.',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: () async {
                              final created = await context
                                  .push<bool>('/settings/vault/setup');
                              if (created == true && mounted) _loadStatus();
                            },
                            child: const Text('Set Up Key Vault'),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color:
                          Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: !_revealed
                        ? Column(
                            children: [
                              const Text('•••• •••• •••• ••••'),
                              const SizedBox(height: 12),
                              FilledButton.tonalIcon(
                                onPressed: _showPassphrase,
                                icon: const HugeIcon(
                                  icon: HugeIcons.strokeRoundedView,
                                  size: 18,
                                ),
                                label: const Text('Show Passphrase'),
                              ),
                            ],
                          )
                        : _passphraseCacheStale ||
                                _cachedPhrase == null ||
                                _cachedPhrase!.isEmpty
                            ? const Text(
                                'Local passphrase copy is outdated or unavailable on this device. Use Change Passphrase to set a fresh 12-word Key Vault Passphrase.',
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      const Text(
                                        'Tip: Store this in your password manager',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                      IconButton(
                                        tooltip: 'Copy',
                                        icon: HugeIcon(
                                          icon: _copied
                                              ? HugeIcons
                                                  .strokeRoundedCheckmarkCircle02
                                              : HugeIcons.strokeRoundedCopy01,
                                          color: _copied ? Colors.green : null,
                                          size: 20,
                                        ),
                                        onPressed: () {
                                          Clipboard.setData(
                                            ClipboardData(text: _cachedPhrase!),
                                          );
                                          setState(() => _copied = true);
                                          _copyResetTimer?.cancel();
                                          _copyResetTimer = Timer(
                                            const Duration(seconds: 2),
                                            () {
                                              if (mounted) {
                                                setState(() => _copied = false);
                                              }
                                            },
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                  SelectableText(
                                    _cachedPhrase!,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _showChangePassphraseModal,
                      child: const Text('Change Passphrase'),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Card(
                    child: SwitchListTile(
                      value: _serverRecoveryEnabled,
                      onChanged: _toggleServerRecovery,
                      title: const Text('Server Recovery'),
                      subtitle: const Text(
                        'Recover chats with your password and email OTP.',
                      ),
                    ),
                  ),
                ],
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
      if (mounted) setState(() => _error = 'Failed to send code: $e');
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
      if (mounted) setState(() => _error = 'Invalid or expired code: $e');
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
        vaultVersion: (updated['version'] as num?)?.toInt() ?? expectedVersion + 1,
      );
      if (mounted) {
        await showNewPassphraseModal(context, mnemonic: newMnemonic);
        if (mounted) Navigator.of(context).maybePop(true);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Failed to change passphrase: $e');
    } finally {
      if (mk != null) KeyVaultCrypto.zeroBytes(mk);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Change Key Vault Passphrase',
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
              if (_otpToken != null)
                const Chip(label: Text('Verified')),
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
                'Device holds your unlocked Master Key from Server-Assisted Recovery. Tap below to generate a new 12-word Key Vault Passphrase.',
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
  final _passCtrl = TextEditingController();
  final _recoverOtpCtrl = TextEditingController();
  final _resetOtpCtrl = TextEditingController();
  bool _loading = true;
  String? _loadError;
  List<Map<String, dynamic>> _devices = const [];
  bool _serverRecoveryEnabled = false;
  bool _showResetSection = false;
  bool _recoverOtpSent = false;
  bool _resetOtpSent = false;
  bool _resetAcknowledged = false;
  bool _busy = false;
  bool _obscurePass = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _passCtrl.dispose();
    _recoverOtpCtrl.dispose();
    _resetOtpCtrl.dispose();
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
      final vault = await vaultService.getVault();
      if (!mounted) return;
      final recoveryEnabled = vault?['serverRecoveryEnabled'] == true;
      setState(() {
        _devices = devices;
        _serverRecoveryEnabled = recoveryEnabled;
        _showResetSection = devices.isEmpty && !recoveryEnabled;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not check your devices: $e';
        _loading = false;
      });
    }
  }

  Future<void> _recoverWithPasswordAndOtp() async {
    final userId = ref.read(authProvider).user?.id;
    if (userId == null || userId.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final vaultService = KeyVaultService(ref.read(secureKeysProvider));
      final otpToken = await vaultService.verifyVaultOtp(
        purpose: 'recover',
        code: _recoverOtpCtrl.text,
      );
      final data = await vaultService.unlockRecovery(
        vaultOtpToken: otpToken,
        password: _passCtrl.text,
      );
      final pepper =
          KeyVaultCrypto.decodeBase64Url(data['perUserPepper'] as String);
      final mk = await KeyVaultCrypto.unwrapMasterKeyFromRecovery(
        userId: userId,
        password: _passCtrl.text,
        perUserPepper: pepper,
        recoveryBlob: data['recoveryBlob'] as String,
        recoverySalt: data['recoverySalt'] as String,
        recoveryKdfAlgo: data['recoveryKdfAlgo'] as String,
        recoveryKdfParams:
            (data['recoveryKdfParams'] as Map<String, dynamic>?) ?? const {},
      );
      KeyVaultCrypto.zeroBytes(pepper);
      await vaultService.storeMasterKey(mk, userId: userId);
      await vaultService.markPassphraseCacheStale(userId);
      KeyVaultCrypto.zeroBytes(mk);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Key Vault recovered. Update your passphrase in Flexiyo Accounts -> Key Vault.',
            ),
          ),
        );
        context.go('/chats');
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Recovery failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetKeyVault() async {
    final userId = ref.read(authProvider).user?.id;
    if (userId == null || userId.isEmpty || !_resetAcknowledged) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final mk = KeyVaultCrypto.generateMasterKey();
    try {
      final bip39 = await Bip39Service.loadFromAsset();
      final newMnemonic = bip39.generateMnemonic();
      final vaultService = KeyVaultService(ref.read(secureKeysProvider));
      final otpToken = await vaultService.verifyVaultOtp(
        purpose: 'reset',
        code: _resetOtpCtrl.text,
      );
      final blob = await KeyVaultCrypto.wrapMasterKey(
        userId: userId,
        masterKey: mk,
        mnemonic: newMnemonic,
      );
      final updated = await vaultService.resetVault(
        vaultOtpToken: otpToken,
        blob: blob,
      );
      await vaultService.storeMasterKey(mk, userId: userId);
      await vaultService.storePassphraseCache(
        userId: userId,
        mnemonic: newMnemonic,
        vaultVersion: (updated['version'] as num?)?.toInt() ?? 1,
      );
      if (mounted) {
        await showNewPassphraseModal(context, mnemonic: newMnemonic);
        if (mounted) context.go('/chats');
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Reset failed: $e');
    } finally {
      KeyVaultCrypto.zeroBytes(mk);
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
                    if (_serverRecoveryEnabled) ...[
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Recover using your login password + Email OTP',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Unlocks all your encrypted chats with zero data loss.',
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _passCtrl,
                                obscureText: _obscurePass,
                                decoration: InputDecoration(
                                  labelText: 'Login password',
                                  border: const OutlineInputBorder(),
                                  suffixIcon: PasswordVisibilityToggle(
                                    obscure: _obscurePass,
                                    onPressed: () => setState(
                                      () => _obscurePass = !_obscurePass,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton(
                                onPressed: _busy
                                    ? null
                                    : () async {
                                        setState(() {
                                          _busy = true;
                                          _error = null;
                                        });
                                        try {
                                          await KeyVaultService(
                                            ref.read(secureKeysProvider),
                                          ).sendVaultOtp('recover');
                                          if (mounted) {
                                            setState(
                                              () => _recoverOtpSent = true,
                                            );
                                          }
                                        } catch (e) {
                                          if (mounted) {
                                            setState(
                                              () => _error =
                                                  'Failed to send code: $e',
                                            );
                                          }
                                        } finally {
                                          if (mounted) {
                                            setState(() => _busy = false);
                                          }
                                        }
                                      },
                                child: Text(
                                  _recoverOtpSent
                                      ? 'Resend Recovery Code'
                                      : 'Send Recovery Code',
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: _recoverOtpCtrl,
                                enabled: _recoverOtpSent,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: '6-digit Email OTP',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 10),
                              FilledButton(
                                onPressed: _busy || !_recoverOtpSent
                                    ? null
                                    : _recoverWithPasswordAndOtp,
                                child: const Text('Verify & Unlock Chats'),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (!_showResetSection)
                      TextButton(
                        onPressed: () =>
                            setState(() => _showResetSection = true),
                        child: const Text("Still can't unlock my account"),
                      ),
                    if (_showResetSection)
                      Card(
                        color: Theme.of(context).colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Reset Key Vault (Last Resort)',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Resetting creates a new Key Vault, signs out any other logged-in devices, and permanently cuts off access to old encrypted chats and Flicks. Relationships and other users\' own messages are kept.',
                              ),
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                value: _resetAcknowledged,
                                onChanged: (v) => setState(
                                  () => _resetAcknowledged = v ?? false,
                                ),
                                title: const Text(
                                  'I understand resetting will make my old encrypted chats and Flicks inaccessible.',
                                ),
                              ),
                              OutlinedButton(
                                onPressed: _busy || !_resetAcknowledged
                                    ? null
                                    : () async {
                                        setState(() {
                                          _busy = true;
                                          _error = null;
                                        });
                                        try {
                                          await KeyVaultService(
                                            ref.read(secureKeysProvider),
                                          ).sendVaultOtp('reset');
                                          if (mounted) {
                                            setState(
                                              () => _resetOtpSent = true,
                                            );
                                          }
                                        } catch (e) {
                                          if (mounted) {
                                            setState(
                                              () => _error =
                                                  'Failed to send code: $e',
                                            );
                                          }
                                        } finally {
                                          if (mounted) {
                                            setState(() => _busy = false);
                                          }
                                        }
                                      },
                                child: Text(
                                  _resetOtpSent
                                      ? 'Resend Reset OTP'
                                      : 'Send Reset OTP',
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: _resetOtpCtrl,
                                enabled: _resetAcknowledged && _resetOtpSent,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: '6-digit Email OTP',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 10),
                              FilledButton(
                                onPressed: _busy ||
                                        !_resetAcknowledged ||
                                        !_resetOtpSent
                                    ? null
                                    : _resetKeyVault,
                                child: const Text(
                                  'Reset & Create New Passphrase',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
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
