import 'dart:async';

import 'package:flexiyo/features/key_vault/bip39_service.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class UnlockVaultScreen extends ConsumerStatefulWidget {
  const UnlockVaultScreen({super.key});

  @override
  ConsumerState<UnlockVaultScreen> createState() => _UnlockVaultScreenState();
}

class _UnlockVaultScreenState extends ConsumerState<UnlockVaultScreen> {
  final _phraseCtrl = TextEditingController();
  Bip39Service? _bip39;
  List<String> _suggestions = const [];
  bool _busy = false;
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
      setState(() => _error = 'Invalid 12 word recovery phrase or checksum.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final vaultService = KeyVaultService(ref.read(secureKeysProvider));
      final vaultJson = await vaultService.getVault();
      if (vaultJson == null) {
        setState(() => _error = 'No key vault found on this account.');
        return;
      }
      final blob = EncryptedVaultBlob.fromJson(vaultJson);
      final mk = await KeyVaultCrypto.unwrapMasterKey(
        userId: userId,
        mnemonic: normalized,
        blob: blob,
      );
      await vaultService.storeMasterKey(mk);
      KeyVaultCrypto.zeroBytes(mk);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Vault unlocked on this device.')),
        );
        Navigator.of(context).maybePop(true);
      }
    } catch (_) {
      setState(() => _error = 'Unable to unlock vault with that phrase.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const FlexiyoAppBar(title: 'Unlock Key Vault', fallbackRoute: '/settings'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Enter your 12 word BIP 39 recovery passphrase to decrypt your Master Key locally on this device.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phraseCtrl,
            maxLines: 3,
            onChanged: _onChanged,
            decoration: const InputDecoration(
              labelText: '12 word recovery phrase',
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
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _unlock,
            child: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Unlock Vault'),
          ),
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
  final _confirmCtrl = TextEditingController();
  Bip39Service? _bip39;
  String? _newMnemonic;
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
        _newMnemonic = svc.generateMnemonic();
      });
    }).catchError((_) {
      if (mounted) {
        setState(() => _error = 'Missing bundled assets/bip39_english.txt wordlist.');
      }
    });
  }

  @override
  void dispose() {
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _rotatePassphrase() async {
    final userId = ref.read(authProvider).user?.id;
    final mnemonic = _newMnemonic;
    if (userId == null || mnemonic == null) return;
    if (!_savedBackedUp) {
      setState(() => _error = 'Confirm that you have written down the new phrase.');
      return;
    }
    if (Bip39Service.normalizeMnemonic(_confirmCtrl.text) != mnemonic) {
      setState(() => _error = 'Confirmation phrase does not match.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    final vaultService = KeyVaultService(ref.read(secureKeysProvider));
    final mk = await vaultService.readMasterKey();
    if (mk == null) {
      setState(() {
        _busy = false;
        _error = 'Unlock your Master Key before changing the recovery phrase.';
      });
      return;
    }
    try {
      final currentVault = await vaultService.getVault();
      if (currentVault == null) {
        setState(() => _error = 'Initialize your key vault first.');
        return;
      }
      final expectedVersion = (currentVault['version'] as num).toInt();
      final blob = await KeyVaultCrypto.wrapMasterKey(
        userId: userId,
        masterKey: mk,
        mnemonic: mnemonic,
      );
      await vaultService.changePassphrase(
        expectedVersion: expectedVersion,
        blob: blob,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Recovery passphrase updated. Same Master Key preserved.')),
        );
        Navigator.of(context).maybePop(true);
      }
    } catch (e) {
      setState(() => _error = 'Failed to update passphrase: $e');
    } finally {
      KeyVaultCrypto.zeroBytes(mk);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Change Recovery Passphrase',
        fallbackRoute: '/settings',
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'This re wraps your existing Master Key with a new 12 word phrase and new salt. No messages, Flicks, or media are touched.',
          ),
          const SizedBox(height: 12),
          if (_newMnemonic != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: SelectableText(
                  _newMnemonic!,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          CheckboxListTile(
            value: _savedBackedUp,
            onChanged: (v) => setState(() => _savedBackedUp = v ?? false),
            title: const Text('I have backed up my new 12 word recovery phrase'),
          ),
          TextField(
            controller: _confirmCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Re enter new 12 word phrase to confirm',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy || _bip39 == null ? null : _rotatePassphrase,
            child: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Save New Recovery Passphrase'),
          ),
        ],
      ),
    );
  }
}
