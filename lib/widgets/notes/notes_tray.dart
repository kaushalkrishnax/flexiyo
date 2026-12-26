import 'package:flexiyo/models/note.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/notes/note_media_widgets.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class NotesTray extends StatefulWidget {
  const NotesTray({
    super.key,
    required this.myProfileId,
    required this.myUsername,
    this.myAvatarUrl,
    required this.notes,
    this.onTapMyEmpty,
    this.onTapMyEmptyWithHint,
    required this.onTapMyNote,
    required this.onTapFriendNote,
    this.onLoadMore,
  });

  final String myProfileId;
  final String myUsername;
  final String? myAvatarUrl;
  final List<NoteItem> notes;
  final VoidCallback? onTapMyEmpty;
  final ValueChanged<String>? onTapMyEmptyWithHint;
  final ValueChanged<NoteItem> onTapMyNote;
  final ValueChanged<NoteItem> onTapFriendNote;
  final VoidCallback? onLoadMore;

  @override
  State<NotesTray> createState() => _NotesTrayState();
}

class _NotesTrayState extends State<NotesTray> {
  late final String _emptyPlaceholder = pickRandomNotePlaceholder();

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().millisecondsSinceEpoch;
    NoteItem? myNote;
    final friendNotes = <NoteItem>[];
    for (final note in widget.notes) {
      if (note.expiresAt <= now) continue;
      if (note.userId == widget.myProfileId) {
        myNote = note;
      } else {
        friendNotes.add(note);
      }
    }

    return Stack(
      alignment: Alignment.bottomLeft,
      children: [
        const ExcludeSemantics(
          child: IgnorePointer(
            child: Opacity(
              opacity: 0,
              child: _FullHeightNoteSpacer(),
            ),
          ),
        ),
        NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (widget.onLoadMore != null &&
                notification.metrics.pixels >=
                    notification.metrics.maxScrollExtent - 120) {
              widget.onLoadMore!();
            }
            return false;
          },
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (myNote == null)
                  _EmptyMyNoteTile(
                    username: widget.myUsername,
                    avatarUrl: widget.myAvatarUrl,
                    placeholder: _emptyPlaceholder,
                    onTap: () {
                      if (widget.onTapMyEmptyWithHint != null) {
                        widget.onTapMyEmptyWithHint!(_emptyPlaceholder);
                      } else {
                        widget.onTapMyEmpty?.call();
                      }
                    },
                  )
                else
                  _ActiveNoteTile(
                    note: myNote,
                    isMine: true,
                    label: 'Your note',
                    onTap: () => widget.onTapMyNote(myNote!),
                  ),
                for (final note in friendNotes) ...[
                  const SizedBox(width: 14),
                  _ActiveNoteTile(
                    note: note,
                    isMine: false,
                    label: note.displayName,
                    onTap: () => widget.onTapFriendNote(note),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _FullHeightNoteSpacer extends StatelessWidget {
  const _FullHeightNoteSpacer();

  @override
  Widget build(BuildContext context) {
    return _NoteAvatarColumn(
      overlapFraction: 0.62,
      avatar: const SizedBox(
        width: kNoteAvatarRadius * 2,
        height: kNoteAvatarRadius * 2,
      ),
      bubble: const _BubbleWithTail(
        backgroundColor: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            NoteMusicHeader(
              title: 'Title',
              artist: 'Artist',
              color: Colors.transparent,
              iconBackgroundColor: Colors.transparent,
              iconSize: 12,
              titleSize: 11.5,
              artistSize: 10.5,
              centered: true,
            ),
            Text(
              'Line one\nLine two',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.15,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 2,
            ),
          ],
        ),
      ),
      label: const Text(
        'Name',
        style: TextStyle(fontSize: 12.5),
        maxLines: 1,
      ),
    );
  }
}

class _NoteAvatarColumn extends StatelessWidget {
  const _NoteAvatarColumn({
    required this.bubble,
    required this.avatar,
    required this.label,
    required this.overlapFraction,
  });

  final Widget bubble;
  final Widget avatar;
  final Widget label;
  final double overlapFraction;

  @override
  Widget build(BuildContext context) {
    const avatarDiameter = kNoteAvatarRadius * 2;
    return SizedBox(
      width: kNoteBubbleMaxWidth + 4,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              Positioned(
                bottom: 0,
                child: avatar,
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  bubble,
                  SizedBox(height: avatarDiameter * overlapFraction),
                ],
              ),
            ],
          ),
          const SizedBox(height: 5),
          label,
        ],
      ),
    );
  }
}

class _EmptyMyNoteTile extends StatelessWidget {
  const _EmptyMyNoteTile({
    required this.username,
    this.avatarUrl,
    required this.placeholder,
    required this.onTap,
  });

  final String username;
  final String? avatarUrl;
  final String placeholder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bubbleBg = isDark ? const Color(0xFF26282E) : const Color(0xFFF0F2F5);
    final bubbleFg = isDark ? Colors.white70 : Colors.black54;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: _NoteAvatarColumn(
        overlapFraction: 0.69,
        avatar: Stack(
          clipBehavior: Clip.none,
          children: [
            UserAvatar(
              username: username,
              avatarUrl: avatarUrl,
              radius: kNoteAvatarRadius,
            ),
            Positioned(
              bottom: 0,
              right: -2,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF33363E) : Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.surface,
                    width: 2,
                  ),
                ),
                child: Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedAdd01,
                    size: 13,
                    color: isDark ? Colors.white : Colors.black,
                  ),
                ),
              ),
            ),
          ],
        ),
        bubble: _BubbleWithTail(
          backgroundColor: bubbleBg,
          child: Text(
            placeholder.replaceAll(RegExp(r'\s*\n+\s*'), ' ').trim(),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.15,
              fontWeight: FontWeight.w500,
              color: bubbleFg,
            ),
            maxLines: 2,
            softWrap: true,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        label: Text(
          'Your note',
          style: TextStyle(
            fontSize: 12.5,
            color: isDark ? Colors.white70 : Colors.black87,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

class _ActiveNoteTile extends StatelessWidget {
  const _ActiveNoteTile({
    required this.note,
    required this.isMine,
    required this.label,
    required this.onTap,
  });

  final NoteItem note;
  final bool isMine;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bubbleBg = resolveNoteColor(note.color, isDark: isDark);
    final bubbleFg = resolveNoteTextColor(bubbleBg);
    final hasText = note.text != null && note.text!.trim().isNotEmpty;
    final hasMusic = note.music != null;
    final topLikers = note.recentLikers.take(3).toList();
    final showLikesRow = isMine && topLikers.isNotEmpty;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: _NoteAvatarColumn(
        overlapFraction: 0.62,
        avatar: UserAvatar(
          username: note.username,
          avatarUrl: note.avatarUrl,
          radius: kNoteAvatarRadius,
        ),
        bubble: Stack(
          clipBehavior: Clip.none,
          children: [
            _BubbleWithTail(
              backgroundColor: bubbleBg,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasMusic)
                    NoteMusicHeader(
                      title: note.music!.title,
                      artist: note.music!.artist,
                      color: bubbleFg,
                      iconBackgroundColor: bubbleBg,
                      iconSize: 12,
                      titleSize: 11.5,
                      artistSize: 10.5,
                      centered: true,
                    ),
                  if (hasText)
                    Text(
                      note.text!.replaceAll(RegExp(r'\s*\n+\s*'), ' ').trim(),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.15,
                        fontWeight: FontWeight.w500,
                        color: bubbleFg,
                      ),
                      maxLines: 2,
                      softWrap: true,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            if (!isMine && note.likedByMe)
              const Positioned(
                top: -6,
                right: -6,
                child: Icon(
                  Icons.favorite_rounded,
                  size: 16,
                  color: Color(0xFFFF1E6E),
                ),
              ),
          ],
        ),
        label: showLikesRow
            ? _RecentLikersStrip(
                likers: topLikers,
                surfaceColor: Theme.of(context).colorScheme.surface,
              )
            : Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
      ),
    );
  }
}

class _BubbleWithTail extends StatelessWidget {
  const _BubbleWithTail({
    required this.backgroundColor,
    required this.child,
  });

  final Color backgroundColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          constraints: const BoxConstraints(
            maxWidth: kNoteBubbleMaxWidth,
            minWidth: 56,
            minHeight: 45,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.14),
                blurRadius: 5,
                offset: const Offset(0, 1.5),
              ),
            ],
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: child,
          ),
        ),
        ThoughtBubbleTail(
          color: backgroundColor,
          lumpSize: 9,
          dotSize: 5,
          gap: 2.5,
          offsetX: -24,
        ),
      ],
    );
  }
}

class _RecentLikersStrip extends StatelessWidget {
  const _RecentLikersStrip({
    required this.likers,
    required this.surfaceColor,
  });

  final List<NoteLiker> likers;
  final Color surfaceColor;

  @override
  Widget build(BuildContext context) {
    const size = 18.0;
    const overlap = 11.0;
    final stackWidth = size + (likers.length - 1) * overlap;

    return SizedBox(
      height: 20,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: stackWidth,
            height: size,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (var i = 0; i < likers.length; i++)
                  Positioned(
                    left: i * overlap,
                    child: Container(
                      width: size,
                      height: size,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: surfaceColor, width: 1.5),
                      ),
                      child: ClipOval(
                        child: UserAvatar(
                          username: likers[i].username,
                          avatarUrl: likers[i].avatarUrl,
                          radius: 8,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 5),
          const Icon(
            Icons.favorite_rounded,
            size: 16,
            color: Color(0xFFFF1E6E),
          ),
        ],
      ),
    );
  }
}

class NoteBubbleContent extends StatelessWidget {
  const NoteBubbleContent({
    super.key,
    this.text,
    this.colorHex,
    this.music,
  });

  final String? text;
  final String? colorHex;
  final dynamic music;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bubbleBg = resolveNoteColor(colorHex, isDark: isDark);
    final bubbleFg = resolveNoteTextColor(bubbleBg);
    final hasText = text != null && text!.trim().isNotEmpty;
    final hasMusic = music != null;

    return Container(
      constraints: const BoxConstraints(
        maxWidth: kNoteBubbleMaxWidth + 24,
        minWidth: 56,
        minHeight: 40,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: bubbleBg,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 5,
            offset: const Offset(0, 1.5),
          ),
        ],
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasMusic)
              NoteMusicHeader(
                title: music.title as String,
                artist: music.artist as String,
                color: bubbleFg,
                iconBackgroundColor: bubbleBg,
                iconSize: 12,
                titleSize: 11.5,
                artistSize: 10.5,
                centered: true,
              ),
            if (hasText)
              Text(
                text!.replaceAll(RegExp(r'\s*\n+\s*'), ' ').trim(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.15,
                  fontWeight: FontWeight.w500,
                  color: bubbleFg,
                ),
                maxLines: 2,
                softWrap: true,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
    );
  }
}
