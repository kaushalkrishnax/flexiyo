import 'package:flexiyo/models/note.dart';
import 'package:flexiyo/models/private_feed_reply.dart';
import 'package:flexiyo/providers/notes_provider.dart';
import 'package:flexiyo/screens/flicks/your_flicks_screen.dart';
import 'package:flexiyo/widgets/notes/notes_tray.dart';
import 'package:flexiyo/widgets/notes/owner_note_sheet.dart';
import 'package:flexiyo/widgets/notes/view_note_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class PrivateFeedReplyParent extends ConsumerWidget {
  const PrivateFeedReplyParent({
    super.key,
    required this.payload,
    required this.isMine,
    required this.maxWidth,
  });

  final PrivateFeedReplyPayload payload;
  final bool isMine;
  final double maxWidth;

  Future<void> _onTapParent(BuildContext context, WidgetRef ref) async {
    if (payload.isFlick) {
      if (isMine) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => YourFlicksScreen(initialFlickId: payload.contentId),
        ),
      );
      return;
    }

    if (payload.isNote) {
      final cached = ref
          .read(notesProvider)
          .notes
          .where((n) => n.id == payload.contentId)
          .firstOrNull;
      NoteItem? found = cached;
      if (found == null) {
        final preview = await ref.read(notesProvider.notifier).fetchPreview(
              payload.contentId,
              expiresAt: payload.expiresAt,
            );
        if (preview != null) {
          found = payload.toNoteItem();
        }
      }
      if (!context.mounted) return;
      if (found == null || found.isExpired) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Note unavailable')),
        );
        return;
      }
      if (!isMine) {
        await OwnerNoteSheet.show(context, found);
      } else {
        await ViewNoteSheet.show(context, found);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final quotedIsMine = !isMine;
    final quoteBg = quotedIsMine
        ? cs.primary.withValues(alpha: 0.38)
        : cs.surfaceContainer;
    final quoteFg = quotedIsMine
        ? cs.onPrimary.withValues(alpha: 0.85)
        : cs.onSurface.withValues(alpha: 0.7);

    Widget parentWidget;
    if (payload.isNote && payload.hasNoteMetadata) {
      parentWidget = NoteBubbleContent(
        text: payload.noteText,
        colorHex: payload.noteColor,
        music: payload.parsedNoteMusic,
      );
    } else if (payload.isNote) {
      parentWidget = Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: quoteBg,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedNote01,
              size: 15,
              color: quoteFg,
            ),
            const SizedBox(width: 6),
            Text(
              'Note unavailable',
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: quoteFg, fontStyle: FontStyle.italic),
            ),
          ],
        ),
      );
    } else {
      final label = 'Flick taken ${formatFlickTakenLabel(payload.createdAt)}';
      parentWidget = Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: quoteBg,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedCamera01,
              size: 15,
              color: quoteFg,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: quoteFg),
              ),
            ),
          ],
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _onTapParent(context, ref),
      child: parentWidget,
    );
  }
}
