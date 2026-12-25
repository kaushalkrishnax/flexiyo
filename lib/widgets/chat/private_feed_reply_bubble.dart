import 'dart:typed_data';

import 'package:flexiyo/models/note.dart';
import 'package:flexiyo/models/private_feed_reply.dart';
import 'package:flexiyo/providers/notes_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class PrivateFeedReplyBubble extends ConsumerStatefulWidget {
  const PrivateFeedReplyBubble({
    super.key,
    required this.payload,
    required this.isMine,
    required this.textColor,
  });

  final PrivateFeedReplyPayload payload;
  final bool isMine;
  final Color textColor;

  @override
  ConsumerState<PrivateFeedReplyBubble> createState() =>
      _PrivateFeedReplyBubbleState();
}

class _PrivateFeedReplyBubbleState
    extends ConsumerState<PrivateFeedReplyBubble> {
  NotePreview? _notePreview;
  Uint8List? _flickBytes;
  bool _loading = false;
  bool _unavailable = false;

  @override
  void initState() {
    super.initState();
    _loadParent();
  }

  @override
  void didUpdateWidget(covariant PrivateFeedReplyBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.payload.contentId != widget.payload.contentId ||
        oldWidget.payload.type != widget.payload.type) {
      _loadParent();
    }
  }

  Future<void> _loadParent() async {
    final payload = widget.payload;
    if (payload.isNote) {
      if (payload.isExpired) {
        if (mounted) {
          setState(() {
            _notePreview = null;
            _unavailable = true;
            _loading = false;
          });
        }
        return;
      }
      setState(() {
        _loading = true;
        _unavailable = false;
      });
      try {
        final preview = await ref.read(notesProvider.notifier).fetchPreview(
              payload.contentId,
              expiresAt: payload.expiresAt,
            );
        if (!mounted) return;
        setState(() {
          _notePreview = preview;
          _unavailable = preview == null;
          _loading = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _unavailable = true;
          _loading = false;
        });
      }
      return;
    }

    if (payload.isFlick) {
      // Only the flick owner receives replies to their flick, so incoming expired replies can still fetch the owner backup.
      final isReplier = widget.isMine;
      if (isReplier && payload.isExpired) {
        if (mounted) {
          setState(() {
            _flickBytes = null;
            _unavailable = true;
            _loading = false;
          });
        }
        return;
      }
      setState(() {
        _loading = true;
        _unavailable = false;
      });
      try {
        final bytes = await ref
            .read(apiServiceProvider)
            .fetchFlickImageBytes('/api/flicks/${payload.contentId}/media');
        if (!mounted) return;
        setState(() {
          _flickBytes = bytes.isNotEmpty ? bytes : null;
          _unavailable = bytes.isEmpty;
          _loading = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _unavailable = true;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mutedBg = widget.isMine
        ? Colors.white.withValues(alpha: 0.14)
        : (isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.06));
    final mutedFg = widget.isMine
        ? Colors.white70
        : (isDark ? Colors.white60 : Colors.black54);

    Widget previewChild;
    if (_loading) {
      previewChild = Text(
        widget.payload.isNote ? 'Loading note...' : 'Loading flick...',
        style: TextStyle(fontSize: 12, color: mutedFg),
      );
    } else if (_unavailable) {
      previewChild = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HugeIcon(
            icon: HugeIcons.strokeRoundedClock01,
            size: 14,
            color: mutedFg,
          ),
          const SizedBox(width: 6),
          Text(
            widget.payload.isNote ? 'Note unavailable' : 'Flick unavailable',
            style: TextStyle(
              fontSize: 12,
              fontStyle: FontStyle.italic,
              color: mutedFg,
            ),
          ),
        ],
      );
    } else if (widget.payload.isNote && _notePreview != null) {
      final note = _notePreview!;
      final tint = resolveNoteColor(note.color, isDark: true);
      final tintFg = resolveNoteTextColor(tint);
      previewChild = Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: tint.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (note.music != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedAudioWave01,
                    size: 12,
                    color: tintFg,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      note.music!.title,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: tintFg,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            if (note.text != null && note.text!.trim().isNotEmpty)
              Text(
                note.text!,
                style: TextStyle(
                  fontSize: 12,
                  color: tintFg.withValues(alpha: 0.92),
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      );
    } else if (widget.payload.isFlick && _flickBytes != null) {
      previewChild = ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Opacity(
          opacity: 0.85,
          child: Image.memory(
            _flickBytes!,
            width: 84,
            height: 110,
            fit: BoxFit.cover,
          ),
        ),
      );
    } else {
      previewChild = Text(
        widget.payload.isNote ? 'Note unavailable' : 'Flick unavailable',
        style: TextStyle(fontSize: 12, color: mutedFg),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: (_notePreview != null || _flickBytes != null)
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: (_notePreview != null || _flickBytes != null)
              ? null
              : BoxDecoration(
                  color: mutedBg,
                  borderRadius: BorderRadius.circular(10),
                ),
          child: previewChild,
        ),
        if (widget.payload.replyText.isNotEmpty)
          Text(
            widget.payload.replyText,
            style: TextStyle(
              color: widget.textColor,
              fontSize: 15,
              height: 1.3,
            ),
          ),
      ],
    );
  }
}
