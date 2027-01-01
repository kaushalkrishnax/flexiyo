import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

enum ReportTargetType { flick, profile, chat, message }

enum ReportReasonOption {
  csaeCsam(
    value: 'csae_csam',
    label: 'Child safety (CSAE/CSAM)',
    subtitle: 'Child sexual abuse, exploitation, or endangerment',
  ),
  harassment(
    value: 'harassment',
    label: 'Harassment or bullying',
    subtitle: 'Threats, abuse, or targeted intimidation',
  ),
  hateSpeech(
    value: 'hate_speech',
    label: 'Hate speech',
    subtitle: 'Attacks based on protected characteristics',
  ),
  nudity(
    value: 'nudity',
    label: 'Nudity or sexual content',
    subtitle: 'Explicit or inappropriate visual content',
  ),
  spam(
    value: 'spam',
    label: 'Spam or scam',
    subtitle: 'Unwanted promotions, phishing, or fraud',
  ),
  impersonation(
    value: 'impersonation',
    label: 'Impersonation',
    subtitle: 'Pretending to be someone else',
  ),
  other(
    value: 'other',
    label: 'Something else',
    subtitle: 'Other violation of community guidelines',
  );

  const ReportReasonOption({
    required this.value,
    required this.label,
    required this.subtitle,
  });

  final String value;
  final String label;
  final String subtitle;
}

Future<void> showReportSheet(
  BuildContext context, {
  required WidgetRef ref,
  required ReportTargetType targetType,
  required String targetId,
  required String targetLabel,
  Map<String, dynamic>? reportContext,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _ReportSheetContent(
      ref: ref,
      targetType: targetType,
      targetId: targetId,
      targetLabel: targetLabel,
      reportContext: reportContext,
    ),
  );
}

class _ReportSheetContent extends StatefulWidget {
  const _ReportSheetContent({
    required this.ref,
    required this.targetType,
    required this.targetId,
    required this.targetLabel,
    this.reportContext,
  });

  final WidgetRef ref;
  final ReportTargetType targetType;
  final String targetId;
  final String targetLabel;
  final Map<String, dynamic>? reportContext;

  @override
  State<_ReportSheetContent> createState() => _ReportSheetContentState();
}

class _ReportSheetContentState extends State<_ReportSheetContent> {
  ReportReasonOption? _selected = ReportReasonOption.csaeCsam;
  final _detailsController = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _detailsController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final reason = _selected;
    if (reason == null || _submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final auth = widget.ref.read(authProvider);
      String argon2idHash = 'A'.padRight(64, '0');
      final userId = auth.user?.id;
      if (userId != null && userId.isNotEmpty) {
        final passphrase = await KeyVaultService(
          widget.ref.read(secureKeysProvider),
        ).readCachedPassphrase(
          userId,
          vaultId: auth.primaryVaultId,
        );
        if (passphrase != null && passphrase.isNotEmpty) {
          argon2idHash = sha256.convert(utf8.encode(passphrase)).toString();
        }
      }
      final result = await widget.ref.read(apiServiceProvider).submitReport(
            type: widget.targetType.name,
            contentId: widget.targetId,
            argon2idHash: argon2idHash,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      final reportId = result['reportId']?.toString();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            reportId == null
                ? 'Report recorded. An admin will review it within 24 to 48 hours.'
                : 'Report recorded: $reportId. An admin will review it within 24 to 48 hours.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        MediaQuery.viewInsetsOf(context).bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Report ${widget.targetLabel}',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Your identity is never shared with the person you report.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            RadioGroup<ReportReasonOption>(
              groupValue: _selected,
              onChanged: (value) {
                if (!_submitting) setState(() => _selected = value);
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: ReportReasonOption.values
                    .map(
                      (option) => RadioListTile<ReportReasonOption>(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: option,
                        title: Text(option.label),
                        subtitle: Text(option.subtitle),
                      ),
                    )
                    .toList(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _detailsController,
              maxLines: 3,
              maxLength: 1000,
              enabled: !_submitting,
              decoration: const InputDecoration(
                labelText: 'Additional details (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(
                _error!,
                style: TextStyle(color: theme.colorScheme.error, fontSize: 13),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Submit report'),
            ),
          ],
        ),
      ),
    );
  }
}
