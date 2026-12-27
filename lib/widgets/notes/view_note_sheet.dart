import 'package:flexiyo/models/note.dart';
import 'package:flexiyo/providers/notes_provider.dart';
import 'package:flexiyo/services/music/itunes_music_service.dart';
import 'package:flexiyo/services/private_feed_reply_sender.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/private_feed_reply_composer.dart';
import 'package:flexiyo/widgets/notes/note_media_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class ViewNoteSheet extends ConsumerStatefulWidget {
  const ViewNoteSheet({
    super.key,
    required this.note,
  });

  final NoteItem note;

  static Future<void> show(BuildContext context, NoteItem note) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => ViewNoteSheet(note: note),
    );
    await MusicPlaybackController.instance.stop();
  }

  @override
  ConsumerState<ViewNoteSheet> createState() => _ViewNoteSheetState();
}

class _ViewNoteSheetState extends ConsumerState<ViewNoteSheet>
    with WidgetsBindingObserver {
  final TextEditingController _replyController = TextEditingController();
  final _playback = MusicPlaybackController.instance;
  late bool _likedByMe;
  bool _sending = false;

  static const _quickEmojis = ['🔥', '😫', '🎧'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _likedByMe = widget.note.likedByMe;
    final music = widget.note.music;
    if (music != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _playback.playOrRestart(music, loop: true);
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _playback.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playback.stop();
    _replyController.dispose();
    super.dispose();
  }

  Future<void> _toggleLike() async {
    final prev = _likedByMe;
    setState(() => _likedByMe = !prev);
    try {
      await ref
          .read(notesProvider.notifier)
          .toggleLike(widget.note.copyWith(likedByMe: prev));
    } catch (e) {
      if (!mounted) return;
      setState(() => _likedByMe = prev);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update like: $e')),
      );
    }
  }

  Future<void> _sendReply(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await sendPrivateFeedReply(
        ref: ref,
        recipientProfileId: widget.note.userId,
        type: 'note',
        contentId: widget.note.id,
        createdAt: widget.note.createdAt,
        expiresAt: widget.note.expiresAt,
        replyText: text,
        note: widget.note,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Replied to ${widget.note.username}')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send reply: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final note = widget.note;
    final bubbleBg = resolveNoteColor(note.color, isDark: isDark);
    final bubbleFg = resolveNoteTextColor(bubbleBg);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 10, 16, 16 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const NoteSheetHandle(),
          const SizedBox(height: 14),
          Text(
            '${note.username} · ${formatRelativeNoteTime(note.createdAt)}',
            style: TextStyle(
              color: cs.onSurface,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              UserAvatar(
                username: note.username,
                avatarUrl: note.avatarUrl,
                radius: 30,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: bubbleBg,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (note.music != null) ...[
                        NoteMusicHeader(
                          title: note.music!.title,
                          artist: note.music!.artist,
                          color: bubbleFg,
                          iconSize: 16,
                          titleSize: 13,
                          artistSize: 12,
                        ),
                        if (note.text != null && note.text!.trim().isNotEmpty)
                          const SizedBox(height: 6),
                      ],
                      if (note.text != null && note.text!.trim().isNotEmpty)
                        Text(
                          note.text!,
                          style: TextStyle(
                            color: bubbleFg,
                            fontSize: 15,
                            height: 1.25,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          PrivateFeedReplyComposer(
            controller: _replyController,
            hintText: 'Reply to ${note.username}',
            isSending: _sending,
            autofocus: true,
            onSend: () => _sendReply(_replyController.text),
            emptyTrailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final emoji in _quickEmojis)
                  GestureDetector(
                    onTap: _sending ? null : () => _sendReply(emoji),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(emoji, style: const TextStyle(fontSize: 20)),
                    ),
                  ),
              ],
            ),
            outsideTrailing: IconButton(
              onPressed: _toggleLike,
              tooltip: _likedByMe ? 'Unlike note' : 'Like note',
              icon: Icon(
                _likedByMe
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: _likedByMe ? const Color(0xFFFF1E6E) : cs.onSurface,
                size: 26,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
