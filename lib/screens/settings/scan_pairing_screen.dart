import 'dart:async';

import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/services/device_pairing_service.dart';
import 'package:flexiyo/services/pairing_qr_code.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

class ScanPairingScreen extends ConsumerStatefulWidget {
  const ScanPairingScreen({super.key});

  @override
  ConsumerState<ScanPairingScreen> createState() => _ScanPairingScreenState();
}

class _ScanPairingScreenState extends ConsumerState<ScanPairingScreen> {
  late final DevicePairingService _pairing;
  MobileScannerController? _scanner;
  final _manualCodeController = TextEditingController();
  final _secretController = TextEditingController();
  final _linkController = TextEditingController();

  bool _manualMode = false;
  bool _claiming = false;
  String? _error;

  bool get _supportsCameraScanner =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _pairing = ref.read(devicePairingProvider);
    if (_supportsCameraScanner) {
      _scanner = MobileScannerController(
        detectionSpeed: DetectionSpeed.noDuplicates,
        formats: const [BarcodeFormat.qrCode],
      );
    } else {
      _manualMode = true;
    }
  }

  @override
  void dispose() {
    _manualCodeController.dispose();
    _secretController.dispose();
    _linkController.dispose();
    _scanner?.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_claiming) return;
    final raw =
        capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
    if (raw == null || raw.isEmpty) return;
    final parsed = PairingTokenUri.tryParse(raw);
    if (parsed == null) {
      setState(() => _error = 'Not a valid Flexiyo pairing QR code.');
      return;
    }
    unawaited(_claim(
      pairingId: parsed.pairingId,
      pairingSecret: parsed.pairingSecret,
    ));
  }

  Future<void> _submitManual() async {
    final link = _linkController.text.trim();
    if (link.isNotEmpty) {
      final parsed = PairingTokenUri.tryParse(link);
      if (parsed == null) {
        setState(() => _error = 'Invalid Flexiyo pairing link.');
        return;
      }
      await _claim(
        pairingId: parsed.pairingId,
        pairingSecret: parsed.pairingSecret,
      );
      return;
    }

    final code = _manualCodeController.text.trim().toUpperCase();
    final secret = _secretController.text.trim();
    if (code.isEmpty || secret.isEmpty) {
      setState(() => _error =
          'Enter both the manual code and pairing secret, or paste the pairing link.');
      return;
    }
    await _claim(manualCode: code, pairingSecret: secret);
  }

  Future<void> _claim({
    String? pairingId,
    String? manualCode,
    required String pairingSecret,
  }) async {
    setState(() {
      _claiming = true;
      _error = null;
    });
    try {
      final result = await _pairing.claimTokenPairing(
        pairingId: pairingId,
        manualCode: manualCode,
        pairingSecret: pairingSecret,
      );
      await ref.read(authProvider.notifier).completePairedLogin(
            token: result.token,
            user: result.user,
          );
      if (!mounted) return;
      context.go('/chats');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _claiming = false;
        _error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pair device'),
        leading: IconButton(
          icon: const HugeIcon(icon: HugeIcons.strokeRoundedArrowLeft02),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/settings');
            }
          },
          tooltip: 'Back',
        ),
        actions: [
          if (_supportsCameraScanner)
            TextButton(
              onPressed: _claiming
                  ? null
                  : () => setState(() {
                        _manualMode = !_manualMode;
                        _error = null;
                      }),
              child: Text(_manualMode ? 'Scan QR' : 'Enter code'),
            ),
        ],
      ),
      body: SafeArea(
        child: _claiming
            ? const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 16),
                    Text('Linking device and importing encryption keys…'),
                  ],
                ),
              )
            : _manualMode || _scanner == null
                ? Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Enter the manual code and pairing secret shown on your trusted device.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 16),
                            TextField(
                              controller: _manualCodeController,
                              textCapitalization: TextCapitalization.characters,
                              decoration: const InputDecoration(
                                labelText: 'Manual code (e.g. ABCD-EFGH)',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _secretController,
                              decoration: const InputDecoration(
                                labelText: 'Pairing secret',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Row(
                              children: [
                                Expanded(child: Divider()),
                                Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 12),
                                  child: Text('OR'),
                                ),
                                Expanded(child: Divider()),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _linkController,
                              decoration: const InputDecoration(
                                labelText:
                                    'Paste pairing link (flexiyo://pair?...)',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            if (_error != null) ...[
                              const SizedBox(height: 12),
                              Text(
                                _error!,
                                style: TextStyle(color: cs.error),
                              ),
                            ],
                            const SizedBox(height: 20),
                            FilledButton(
                              onPressed: _submitManual,
                              child: const Text('Pair and sign in'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : Stack(
                    children: [
                      MobileScanner(
                        controller: _scanner!,
                        onDetect: _onDetect,
                      ),
                      if (_error != null)
                        Positioned(
                          left: 16,
                          right: 16,
                          bottom: 24,
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: cs.errorContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: cs.onErrorContainer),
                            ),
                          ),
                        ),
                    ],
                  ),
      ),
    );
  }
}
