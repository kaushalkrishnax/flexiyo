import 'dart:async';

import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/conversation_crypto_provider.dart';
import 'package:flexiyo/services/device_pairing_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:qr_flutter/qr_flutter.dart';

enum _PairingPhase { creating, ready, expired, failed }

class PairDeviceScreen extends ConsumerStatefulWidget {
  const PairDeviceScreen({super.key});

  @override
  ConsumerState<PairDeviceScreen> createState() => _PairDeviceScreenState();
}

class _PairDeviceScreenState extends ConsumerState<PairDeviceScreen> {
  late final DevicePairingService _pairing;
  _PairingPhase _phase = _PairingPhase.creating;
  PairingTokenInitResult? _tokenResult;
  String? _error;
  DateTime? _expiresAt;
  Duration _remaining = Duration.zero;
  Timer? _ticker;

  String? get _userId => ref.read(authProvider).user?.id;

  @override
  void initState() {
    super.initState();
    _pairing = ref.read(devicePairingProvider);
    _start();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    _ticker?.cancel();
    final userId = _userId;
    if (userId == null) {
      if (!mounted) return;
      setState(() {
        _phase = _PairingPhase.failed;
        _error = 'Sign in to pair a device.';
      });
      return;
    }

    setState(() {
      _phase = _PairingPhase.creating;
      _error = null;
    });

    try {
      final result = await _pairing.initTokenPairing(userId);
      if (!mounted) return;
      final expiry =
          DateTime.fromMillisecondsSinceEpoch(result.expiresAt * 1000);
      setState(() {
        _tokenResult = result;
        _expiresAt = expiry;
        _remaining = expiry.difference(DateTime.now());
        _phase = _PairingPhase.ready;
      });
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _PairingPhase.failed;
        _error = e.toString();
      });
    }
  }

  void _tick() {
    final expiry = _expiresAt;
    if (expiry == null || !mounted) return;
    final left = expiry.difference(DateTime.now());
    if (left.isNegative || left == Duration.zero) {
      _ticker?.cancel();
      setState(() {
        _remaining = Duration.zero;
        _phase = _PairingPhase.expired;
      });
      return;
    }
    setState(() => _remaining = left);
  }

  String _formatCountdown(Duration d) {
    final total = d.inSeconds.clamp(0, 3600);
    final m = (total ~/ 60).toString();
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _copyText(String value, String label) {
    Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$label copied to clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Link a device'),
        leading: IconButton(
          icon: const HugeIcon(icon: HugeIcons.strokeRoundedArrowLeft01),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/settings/devices');
            }
          },
          tooltip: 'Back',
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Scan this QR code or enter the manual code on your new device (Login screen → Settings → Pair device).',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (_phase == _PairingPhase.creating)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_phase == _PairingPhase.ready &&
                      _tokenResult != null) ...[
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: QrImageView(
                          data: _tokenResult!.qrUri,
                          size: 220,
                          backgroundColor: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Expires in ${_formatCountdown(_remaining)}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Manual pairing code',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Expanded(
                                  child: SelectableText(
                                    _tokenResult!.manualCode,
                                    style:
                                        theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.5,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: const HugeIcon(
                                      icon: HugeIcons.strokeRoundedCopy01),
                                  onPressed: () => _copyText(
                                    _tokenResult!.manualCode,
                                    'Manual code',
                                  ),
                                ),
                              ],
                            ),
                            const Divider(height: 16),
                            Text(
                              'Pairing secret (kept off server)',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Expanded(
                                  child: SelectableText(
                                    _tokenResult!.pairingSecret,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: const HugeIcon(
                                      icon: HugeIcons.strokeRoundedCopy01),
                                  onPressed: () => _copyText(
                                    _tokenResult!.pairingSecret,
                                    'Pairing secret',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () => _copyText(
                        _tokenResult!.qrUri,
                        'Pairing link',
                      ),
                      icon: const HugeIcon(icon: HugeIcons.strokeRoundedCopy01),
                      label: const Text('Copy pairing link'),
                    ),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: cs.errorContainer.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _phase == _PairingPhase.expired
                            ? 'This pairing code has expired.'
                            : (_error ?? 'Could not create pairing code.'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: cs.onErrorContainer),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _start,
                      child: const Text('Generate new code'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
