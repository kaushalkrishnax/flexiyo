import 'package:flexiyo/services/link_preview_service.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> confirmAndOpenExternalLink(
  BuildContext context,
  String rawUrl,
) async {
  final normalized = LinkPreviewService.normalizeUrl(rawUrl);
  final uri = Uri.tryParse(normalized);
  if (uri == null) return;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      final mutedColor =
          isDark ? const Color(0xFF8B98A5) : const Color(0xFF64748B);
      return AlertDialog(
        title: const Text("You're leaving your app"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              normalized,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: mutedColor,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'The link you have clicked will open in an external browser or app. Would you like to continue?',
            ),
          ],
        ),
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
      );
    },
  );

  if (confirmed == true) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
