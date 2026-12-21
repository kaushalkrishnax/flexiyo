import 'dart:async';

import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/services/device_pairing_service.dart';
import 'package:flexiyo/services/pairing_qr_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

class ScanPairingScreen extends ConsumerStatefulWidget {
  const ScanPairingScreen({super.key});

  @override
  ConsumerState<ScanPairingScreen> createState() => _ScanPairingScreenState();
}

class _ScanPairingScreenState extends ConsumerState<ScanPairingScreen> {
  late final DevicePairingService _pairing;
  MobileScannerController? _scanner;
  bool _processing = false;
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
    }
  }

  @override
  void dispose() {
    _scanner?.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_processing) return;
    final raw =
        capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
    if (raw == null || raw.isEmpty) return;
    final parsed = PairingTokenUri.tryParse(raw);
    if (parsed == null) {
      setState(() => _error = 'Not a valid Flexiyo pairing QR code.');
      return;
    }
    unawaited(_approve(
      sessionId: parsed.pairingId,
      pairingSecret: parsed.pairingSecret,
    ));
  }

  Future<void> _showEnterLinkSheet() async {
    final linkController = TextEditingController();
    final codeController = TextEditingController();
    final secretController = TextEditingController();
    String? sheetError;

    final submitted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final cs = Theme.of(ctx).colorScheme;
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              4,
              20,
              MediaQuery.viewInsetsOf(ctx).bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Enter Pairing Link',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: linkController,
                  decoration: const InputDecoration(
                    labelText: 'Paste pairing link (flexiyo://pair?...)',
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
                  controller: codeController,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Manual code (e.g. ABCD-EFGH)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: secretController,
                  decoration: const InputDecoration(
                    labelText: 'Pairing secret',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (sheetError != null) ...[
                  const SizedBox(height: 10),
                  Text(sheetError!, style: TextStyle(color: cs.error)),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () {
                    final link = linkController.text.trim();
                    final code = codeController.text.trim();
                    final secret = secretController.text.trim();
                    if (link.isNotEmpty) {
                      if (PairingTokenUri.tryParse(link) == null) {
                        setSheetState(
                          () => sheetError = 'Invalid Flexiyo pairing link.',
                        );
                        return;
                      }
                      Navigator.of(ctx).pop(true);
                      return;
                    }
                    if (code.isEmpty || secret.isEmpty) {
                      setSheetState(
                        () => sheetError =
                            'Paste a pairing link or enter both code and secret.',
                      );
                      return;
                    }
                    Navigator.of(ctx).pop(true);
                  },
                  child: const Text('Link Device'),
                ),
              ],
            ),
          );
        },
      ),
    );

    final link = linkController.text.trim();
    final code = codeController.text.trim().toUpperCase();
    final secret = secretController.text.trim();
    linkController.dispose();
    codeController.dispose();
    secretController.dispose();

    if (submitted != true || !mounted) return;
    if (link.isNotEmpty) {
      final parsed = PairingTokenUri.tryParse(link);
      if (parsed != null) {
        await _approve(
          sessionId: parsed.pairingId,
          pairingSecret: parsed.pairingSecret,
        );
      }
      return;
    }
    await _approve(manualCode: code, pairingSecret: secret);
  }

  Future<void> _approve({
    String? sessionId,
    String? manualCode,
    required String pairingSecret,
  }) async {
    final user = ref.read(authProvider).user;
    if (user == null) {
      setState(() => _error = 'Sign in on your primary device first.');
      return;
    }

    setState(() {
      _processing = true;
      _error = null;
    });
    try {
      await _pairing.approveCompanionPairingAndTransferKeys(
        sessionId: sessionId,
        manualCode: manualCode,
        pairingSecret: pairingSecret,
        currentUser: user,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Device linked and keys transferred.')),
      );
      if (context.canPop()) {
        context.pop(true);
      } else {
        context.go('/settings/devices');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _processing = false;
        _error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_scanner != null)
            MobileScanner(
              controller: _scanner!,
              onDetect: _onDetect,
            )
          else
            const ColoredBox(
              color: Color(0xFF0B0D10),
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'Camera scanning is available on Android. Use Enter Pairing Link below.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
              ),
            ),
          if (_scanner != null)
            IgnorePointer(
              child: CustomPaint(
                painter: _ScannerCutoutPainter(),
              ),
            ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const HugeIcon(
                          icon: HugeIcons.strokeRoundedArrowLeft02,
                          color: Colors.white,
                        ),
                        tooltip: 'Back',
                        onPressed: () {
                          if (context.canPop()) {
                            context.pop();
                          } else {
                            context.go('/settings/devices');
                          }
                        },
                      ),
                      const SizedBox(width: 4),
                      const Text(
                        'Scan QR Code',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                if (_processing)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 24),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 14),
                        Text(
                          'Linking device and transferring keys...',
                          style: TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                  )
                else if (_error != null)
                  Container(
                    margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
                  child: FilledButton.tonalIcon(
                    onPressed: _processing ? null : _showEnterLinkSheet,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      backgroundColor: Colors.white.withValues(alpha: 0.18),
                      foregroundColor: Colors.white,
                    ),
                    icon: const HugeIcon(
                      icon: HugeIcons.strokeRoundedLink01,
                      size: 20,
                      color: Colors.white,
                    ),
                    label: const Text('Enter Pairing Link'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScannerCutoutPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final cutoutSide = (size.shortestSide * 0.68).clamp(200.0, 280.0);
    final left = (size.width - cutoutSide) / 2;
    final top = (size.height - cutoutSide) / 2 - 20;
    final cutoutRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, cutoutSide, cutoutSide),
      const Radius.circular(20),
    );

    final fullPath = Path()..addRect(Offset.zero & size);
    final holePath = Path()..addRRect(cutoutRect);
    final overlayPath = Path.combine(
      PathOperation.difference,
      fullPath,
      holePath,
    );

    canvas.drawPath(
      overlayPath,
      Paint()..color = const Color(0xAA000000),
    );
    canvas.drawRRect(
      cutoutRect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(covariant _ScannerCutoutPainter oldDelegate) => false;
}
