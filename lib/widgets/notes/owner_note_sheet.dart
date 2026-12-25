import 'package:flexiyo/models/note.dart';
import 'package:flexiyo/providers/notes_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/music/itunes_music_service.dart';
import 'package:flexiyo/services/private_feed_reply_sender.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/notes/add_note_screen.dart';
import 'package:flexiyo/widgets/notes/note_media_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class OwnerNoteSheet extends ConsumerStatefulWidget {
  const OwnerNoteSheet({
    super.key,
    required this.note,
  });

  final NoteItem note;

  static Future<void> show(BuildContext context, NoteItem note) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kNoteSheetBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => OwnerNoteSheet(note: note),
    );
    await MusicPlaybackController.instance.stop();
  }

  @override
  ConsumerState<OwnerNoteSheet> createState() => _OwnerNoteSheetState();
}

class _OwnerNoteSheetState extends ConsumerState<OwnerNoteSheet>
    with WidgetsBindingObserver {
  final _playback = MusicPlaybackController.instance;
  List<NoteLiker> _likes = const [];
  bool _loadingLikes = true;
  bool _loadingMoreLikes = false;
  bool _hasMoreLikes = false;
  int _likesNextOffset = 0;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadLikes();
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
    super.dispose();
  }

  Future<void> _loadLikes() async {
    try {
      final page = await ref
          .read(apiServiceProvider)
          .getNoteLikesPage(widget.note.id, limit: 10, offset: 0);
      if (!mounted) return;
      setState(() {
        _likes = page.likes;
        _hasMoreLikes = page.hasMore;
        _likesNextOffset = page.nextOffset;
        _loadingLikes = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingLikes = false);
    }
  }

  Future<void> _loadMoreLikes() async {
    if (_loadingLikes || _loadingMoreLikes || !_hasMoreLikes) return;
    setState(() => _loadingMoreLikes = true);
    try {
      final page = await ref
          .read(apiServiceProvider)
          .getNoteLikesPage(widget.note.id, limit: 10, offset: _likesNextOffset);
      if (!mounted) return;
      final existing = _likes.map((l) => l.userId).toSet();
      final incoming =
          page.likes.where((l) => !existing.contains(l.userId)).toList();
      setState(() {
        _likes = [..._likes, ...incoming];
        _hasMoreLikes = page.hasMore;
        _likesNextOffset = page.nextOffset;
        _loadingMoreLikes = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMoreLikes = false);
    }
  }

  Future<void> _openDm(NoteLiker liker) async {
    try {
      final chatId = await ensureDirectChatId(ref, liker.userId);
      if (!mounted) return;
      Navigator.of(context).pop();
      context.go('/chats/$chatId');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open chat: $e')),
      );
    }
  }

  Future<void> _deleteNote() async {
    if (_deleting) return;
    setState(() => _deleting = true);
    try {
      await ref.read(notesProvider.notifier).deleteNote(widget.note.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete note: $e')),
      );
    }
  }

  Future<void> _replaceNote() async {
    await _playback.stop();
    if (!mounted) return;
    Navigator.of(context).pop();
    await AddNoteScreen.show(context);
  }

  @override
  Widget build(BuildContext context) {
    final note = widget.note;
    final accentPink = Theme.of(context).colorScheme.primary;
    final maxHeight = MediaQuery.of(context).size.height * 0.78;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const NoteSheetHandle(),
            const SizedBox(height: 16),
            UserAvatar(
              username: note.username,
              avatarUrl: note.avatarUrl,
              radius: 36,
            ),
            const SizedBox(height: 12),
            if (note.music != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: NoteMusicHeader(
                  title: note.music!.title,
                  artist: note.music!.artist,
                  color: Colors.white,
                  iconBackgroundColor: kNoteSheetBackground,
                  iconSize: 16,
                  titleSize: 13.5,
                  artistSize: 12.5,
                  centered: true,
                ),
              ),
              const SizedBox(height: 6),
            ],
            if (note.text != null && note.text!.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  note.text!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            const SizedBox(height: 10),
            Text(
              'Shared with ${note.audience.label} · ${formatRelativeNoteTime(note.createdAt)}',
              style: const TextStyle(color: Colors.white54, fontSize: 12.5),
            ),
            const SizedBox(height: 16),
            if (_loadingLikes)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white70,
                  ),
                ),
              )
            else if (_likes.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Text(
                  'No likes yet',
                  style: TextStyle(color: Colors.white54, fontSize: 13.5),
                ),
              )
            else
              Flexible(
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (notification.metrics.pixels >=
                        notification.metrics.maxScrollExtent - 80) {
                      _loadMoreLikes();
                    }
                    return false;
                  },
                  child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _likes.length + (_loadingMoreLikes ? 1 : 0),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemBuilder: (context, index) {
                    if (index >= _likes.length) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white54,
                            ),
                          ),
                        ),
                      );
                    }
                    final liker = _likes[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              UserAvatar(
                                username: liker.username,
                                avatarUrl: liker.avatarUrl,
                                radius: 22,
                              ),
                              Positioned(
                                bottom: -2,
                                right: -2,
                                child: Container(
                                  width: 18,
                                  height: 18,
                                  decoration: const BoxDecoration(
                                    color: kNoteSheetBackground,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Center(
                                    child: HugeIcon(
                                      icon: HugeIcons.strokeRoundedFavourite,
                                      size: 12,
                                      color: Color(0xFFFF375F),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  liker.displayName,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  '@${liker.username}',
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => _openDm(liker),
                            tooltip: 'Message',
                            icon: const HugeIcon(
                              icon: HugeIcons.strokeRoundedSent,
                              size: 20,
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                ),
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _replaceNote,
                style: FilledButton.styleFrom(
                  backgroundColor: accentPink,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  'Leave a new note',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _deleting ? null : _deleteNote,
              child: _deleting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white54,
                      ),
                    )
                  : const Text(
                      'Delete note',
                      style: TextStyle(
                        color: Color(0xFFFF453A),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
