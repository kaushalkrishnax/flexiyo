import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/services/link_preview_service.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> confirmAndOpenExternalLink(
  BuildContext context,
  String rawUrl,
) async {
  final normalized = LinkPreviewService.normalizeUrl(rawUrl);
  final uri = Uri.tryParse(normalized);
  if (uri == null) return;

  final confirmed = await showAppPopup<bool>(
    context: context,
    maxWidth: 420,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return AppPopup(
        title: "You're leaving our app",
        subtitle: normalized,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Go Back'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Continue'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
          child: Text(
            'The link you have clicked will open in an external browser or app. Would you like to continue?',
            style: TextStyle(color: cs.onSurfaceVariant, height: 1.4),
          ),
        ),
      );
    },
  );

  if (confirmed == true) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
