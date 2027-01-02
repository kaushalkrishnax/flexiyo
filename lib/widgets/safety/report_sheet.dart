import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/common/flexiyo_gap.dart';
import 'package:flexiyo/widgets/common/flexiyo_option_row.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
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
  await showAppPopup<void>(
    context: context,
    mobileFullScreen: false,
    builder: (ctx) => _ReportSheetContent(
      parentContext: context,
      ref: ref,
      targetType: targetType,
      targetId: targetId,
      targetLabel: targetLabel,
    ),
  );
}

class _ReportSheetContent extends StatefulWidget {
  const _ReportSheetContent({
    required this.parentContext,
    required this.ref,
    required this.targetType,
    required this.targetId,
    required this.targetLabel,
  });

  final BuildContext parentContext;
  final WidgetRef ref;
  final ReportTargetType targetType;
  final String targetId;
  final String targetLabel;

  @override
  State<_ReportSheetContent> createState() => _ReportSheetContentState();
}

class _ReportSheetContentState extends State<_ReportSheetContent> {
  ReportReasonOption? _selected;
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
    final messenger = ScaffoldMessenger.maybeOf(widget.parentContext) ??
        ScaffoldMessenger.maybeOf(context);
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final details = _detailsController.text.trim();
      final result = await widget.ref.read(apiServiceProvider).submitReport(
            type: widget.targetType.name,
            contentId: widget.targetId,
            reason: reason.value,
            details: details.isEmpty ? null : details,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      final reportId = result['reportId']?.toString();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            reportId == null
                ? 'Report recorded. We will review it within 24 to 48 hours.'
                : 'Report recorded ($reportId). We will review it within 24 to 48 hours.',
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
    final cs = Theme.of(context).colorScheme;
    final canSubmit = _selected != null && !_submitting;
    return AppPopup(
      title: 'Report ${widget.targetLabel}',
      subtitle: 'Your identity is never shared with the person you report.',
      leading: HugeIcon(
        icon: HugeIcons.strokeRoundedShield01,
        color: cs.primary,
        size: 22,
      ),
      footer: SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: canSubmit ? _submit : null,
          child: _submitting
              ? const FlexiyoSpinner(size: FlexiyoSpacing.s18, strokeWidth: 2)
              : const Text('Submit report'),
        ),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FlexiyoOptionGroup<ReportReasonOption>(
              children: [
                for (final option in ReportReasonOption.values)
                  FlexiyoOptionRow<ReportReasonOption>(
                    value: option,
                    title: option.label,
                    subtitle: option.subtitle,
                    selected: _selected == option,
                    enabled: !_submitting,
                    onTap: () => setState(() => _selected = option),
                  ),
              ],
            ),
            const FlexiyoGap.v(FlexiyoSpacing.s12),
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
              const FlexiyoGap.v(FlexiyoSpacing.s6),
              Text(
                _error!,
                style: TextStyle(
                  color: cs.error,
                  fontSize: FlexiyoText.sizeSm,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
