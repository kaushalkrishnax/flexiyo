import 'dart:async';

import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/core/layout/breakpoints.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class AccountDataScreen extends ConsumerStatefulWidget {
  const AccountDataScreen({super.key});

  @override
  ConsumerState<AccountDataScreen> createState() => _AccountDataScreenState();
}

class _AccountDataScreenState extends ConsumerState<AccountDataScreen> {
  Map<String, dynamic>? _exportJob;
  Map<String, dynamic>? _resetJob;
  bool _busy = false;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _resetJob?['status'] == 'scheduled') {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final svc = KeyVaultService(ref.read(secureKeysProvider));
    try {
      final results = await Future.wait([
        svc.getCurrentExport(),
        svc.getAccountResetStatus(),
      ]);
      if (mounted) {
        setState(() {
          _exportJob = results[0];
          _resetJob = results[1];
        });
      }
    } catch (_) {}
  }

  Future<void> _requestExport() async {
    setState(() => _busy = true);
    try {
      final svc = KeyVaultService(ref.read(secureKeysProvider));
      final job = await svc.requestExport();
      if (mounted) {
        setState(() => _exportJob = job);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'Export queued. You will receive an email link when ready.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scheduleReset() async {
    setState(() => _busy = true);
    try {
      final svc = KeyVaultService(ref.read(secureKeysProvider));
      final job = await svc.scheduleAccountReset(includeExport: false);
      if (mounted) {
        setState(() => _resetJob = job);
      }
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelReset() async {
    setState(() => _busy = true);
    try {
      final svc = KeyVaultService(ref.read(secureKeysProvider));
      final job = await svc.cancelAccountReset();
      if (mounted) {
        setState(() => _resetJob = job);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'Reset canceled. Any requested export will still finish.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _formatCountdown(int resetAtSec) {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final left = resetAtSec - nowSec;
    if (left <= 0) return 'Processing';
    final h = left ~/ 3600;
    final m = (left % 3600) ~/ 60;
    final s = left % 60;
    return '${h}h ${m}m ${s}s remaining';
  }

  @override
  Widget build(BuildContext context) {
    final resetStatus = _resetJob?['status'] as String?;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final resetAt = (_resetJob?['resetAt'] as num?)?.toInt();

    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'Download & Reset',
        fallbackRoute: '/settings',
      ),
      body: ResponsiveCenter(
        maxWidth: 720,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side:
                    BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: HugeIcon(
                            icon: HugeIcons.strokeRoundedDownload01,
                            color: cs.onPrimaryContainer,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Download All Data',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                'Export your account snapshot',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Creates an encrypted snapshot ZIP in private storage. When ready, you receive a password-gated link valid for 24 hours.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    if (_exportJob != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Latest Export',
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    'Status: ${_exportJob!['status'] ?? 'unknown'}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Chip(
                              label: Text(
                                (_exportJob!['status'] ?? 'pending')
                                    .toString()
                                    .toUpperCase(),
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _busy ? null : _requestExport,
                      icon: const HugeIcon(
                        icon: HugeIcons.strokeRoundedArchive,
                        size: 18,
                      ),
                      label: const Text('Request Data Export'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: cs.error.withValues(alpha: 0.35)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: cs.errorContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: HugeIcon(
                            icon: HugeIcons.strokeRoundedRefresh,
                            color: cs.onErrorContainer,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Reset Account',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: cs.error,
                                ),
                              ),
                              Text(
                                '48-hour cancelable countdown',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Schedules deletion of your sent messages, Flicks, and owned media after a 48-hour cancelable countdown. Your Key Vault, Master Key, login, and relationships stay intact.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (resetStatus == 'scheduled' && resetAt != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: cs.errorContainer.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Account Reset Scheduled',
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    _formatCountdown(resetAt),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              onPressed: _busy ? null : _cancelReset,
                              child: const Text('Cancel Reset'),
                            ),
                          ],
                        ),
                      )
                    else
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          backgroundColor: cs.errorContainer,
                          foregroundColor: cs.onErrorContainer,
                        ),
                        onPressed: _busy ? null : _scheduleReset,
                        icon: const HugeIcon(
                          icon: HugeIcons.strokeRoundedDelete02,
                          size: 18,
                        ),
                        label: const Text('Schedule 48h Account Reset'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
