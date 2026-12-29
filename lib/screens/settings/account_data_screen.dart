import 'dart:async';

import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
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
  bool _includeExport = true;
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
      final exportJob = await svc.getCurrentExport();
      final resetJob = await svc.getAccountResetStatus();
      if (mounted) {
        setState(() {
          _exportJob = exportJob;
          _resetJob = resetJob;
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
          const SnackBar(content: Text('Export queued. You will receive an email link when ready.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scheduleReset() async {
    setState(() => _busy = true);
    try {
      final svc = KeyVaultService(ref.read(secureKeysProvider));
      final job = await svc.scheduleAccountReset(includeExport: _includeExport);
      if (mounted) {
        setState(() => _resetJob = job);
      }
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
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
          const SnackBar(content: Text('Reset canceled. Any requested export will still finish.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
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
    final resetAt = (_resetJob?['resetAt'] as num?)?.toInt();

    return Scaffold(
      appBar: const FlexiyoAppBar(title: 'Download & Reset', fallbackRoute: '/settings'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Download All Data', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          const Text(
            'Creates an encrypted snapshot ZIP in private storage. When ready, you receive a password gated link valid for 24 hours.',
          ),
          if (_exportJob != null) ...[
            const SizedBox(height: 10),
            Card(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: ListTile(
                title: const Text('Latest Export'),
                subtitle: Text('Status: ${_exportJob!['status'] ?? 'unknown'}'),
                trailing: Chip(
                  label: Text(
                    (_exportJob!['status'] ?? 'pending').toString().toUpperCase(),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          FilledButton(
            onPressed: _busy ? null : _requestExport,
            child: const Text('Request Data Export'),
          ),
          const Divider(height: 32),
          Text('Reset Account', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          const Text(
            'Schedules deletion of your sent messages, Flicks, and owned media after a 48 hour cancelable countdown. Your Key Vault, Master Key, login, and relationships stay intact.',
          ),
          if (resetStatus == 'scheduled' && resetAt != null) ...[
            const SizedBox(height: 10),
            Card(
              child: ListTile(
                title: const Text('Account Reset Scheduled'),
                subtitle: Text(_formatCountdown(resetAt)),
                trailing: TextButton(
                  onPressed: _busy ? null : _cancelReset,
                  child: const Text('Cancel Reset'),
                ),
              ),
            ),
          ] else ...[
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _includeExport,
              onChanged: (v) => setState(() => _includeExport = v ?? false),
              title: const Text('Download my data up to now before resetting'),
            ),
            FilledButton.tonal(
              onPressed: _busy ? null : _scheduleReset,
              child: const Text('Schedule 48h Account Reset'),
            ),
          ],
        ],
      ),
    );
  }
}
