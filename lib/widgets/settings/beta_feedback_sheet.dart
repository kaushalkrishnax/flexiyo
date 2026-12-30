import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/services/beta_diagnostics.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// In-app feedback & diagnostic log popup for closed beta testing.
Future<void> showBetaFeedbackPopup(
  BuildContext context, {
  Future<void> Function(String feedback, bool includeLogs)? onSubmit,
}) async {
  final ctrl = TextEditingController();
  var includeLogs = true;
  await showAppPopup<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final cs = Theme.of(ctx).colorScheme;
        return AppPopup(
          title: 'Send feedback',
          subtitle: 'Help improve Flexiyo during closed beta',
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(
                  ClipboardData(text: BetaDiagnostics.dumpReport()),
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Diagnostics copied')),
                );
              },
              child: const Text('Copy logs'),
            ),
            FilledButton(
              onPressed: () async {
                final text = ctrl.text.trim();
                if (text.isEmpty) return;
                BetaDiagnostics.trackEvent('beta_feedback_submitted', {
                  'includeLogs': includeLogs,
                  'len': text.length,
                });
                await onSubmit?.call(text, includeLogs);
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Submit'),
            ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: ctrl,
                  maxLines: 4,
                  style: TextStyle(color: cs.onSurface),
                  decoration: InputDecoration(
                    hintText: 'Describe a bug, idea, or friction point...',
                    hintStyle: TextStyle(color: cs.onSurfaceVariant),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(FlexiyoRadius.base),
                    ),
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: includeLogs,
                  onChanged: (v) => setState(() => includeLogs = v ?? true),
                  title: Text(
                    'Include anonymized diagnostics',
                    style: TextStyle(
                      fontSize: FlexiyoText.sizeXs,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  ctrl.dispose();
}
