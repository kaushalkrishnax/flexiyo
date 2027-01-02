import 'package:flexiyo/core/seen_status.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/compact_profile_item.dart';
import 'package:flexiyo/widgets/groups/group_avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hugeicons/hugeicons.dart';

class InboxSearchSectionHeader extends StatelessWidget {
  const InboxSearchSectionHeader(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          color: isDark ? Colors.white60 : Colors.black54,
        ),
      ),
    );
  }
}

class InboxUserTile extends StatelessWidget {
  const InboxUserTile({
    super.key,
    required this.user,
    required this.onTap,
    required this.onStartChat,
  });

  final UserProfile user;
  final VoidCallback onTap;
  final VoidCallback onStartChat;

  @override
  Widget build(BuildContext context) {
    final displayName = (user.name?.trim().isNotEmpty ?? false)
        ? user.name!.trim()
        : user.username;
    return CompactProfileItem(
      username: user.username,
      displayName: displayName,
      subtitle: '@${user.username}',
      avatarUrl: user.avatarUrl,
      avatarRadius: 24,
      onTap: onTap,
    );
  }
}

class InboxNotesRail extends StatelessWidget {
  const InboxNotesRail({
    super.key,
    required this.myUsername,
    this.myAvatarUrl,
    required this.chats,
    required this.onSelectChat,
  });

  final String myUsername;
  final String? myAvatarUrl;
  final List<Chat> chats;
  final ValueChanged<Chat> onSelectChat;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final labelColor = isDark ? Colors.white70 : Colors.black87;

    return SizedBox(
      height: 112,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        scrollDirection: Axis.horizontal,
        itemCount: 1 + chats.length,
        separatorBuilder: (_, __) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          if (index == 0) {
            return SizedBox(
              width: 78,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      UserAvatar(
                        username: myUsername,
                        avatarUrl: myAvatarUrl,
                        radius: 34,
                      ),
                      Positioned(
                        top: -2,
                        left: -2,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color:
                                isDark ? const Color(0xFF333333) : Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.15),
                                blurRadius: 4,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: HugeIcon(
                            icon: HugeIcons.strokeRoundedAdd01,
                            size: 16,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Your note',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            );
          }

          final conv = chats[index - 1];
          final hasUnread = conv.unreadCount > 0;

          return GestureDetector(
            onTap: () => onSelectChat(conv),
            child: SizedBox(
              width: 78,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UserAvatar(
                    username: conv.otherUsername,
                    avatarUrl: conv.otherAvatarUrl,
                    radius: 34,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    conv.otherUsername,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: hasUnread ? FontWeight.w600 : FontWeight.w400,
                      color: labelColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class InboxChatTile extends StatefulWidget {
  const InboxChatTile({
    super.key,
    required this.chat,
    required this.currentUserId,
    required this.isDark,
    required this.onTap,
    this.isSelected = false,
    this.onLongPress,
    this.onCameraTap,
    this.onJoinCall,
  });

  final Chat chat;
  final String? currentUserId;
  final bool isDark;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onCameraTap;
  final VoidCallback? onJoinCall;

  @override
  State<InboxChatTile> createState() => InboxChatTileState();
}

class InboxChatTileState extends State<InboxChatTile> {
  static final Map<String, ({String? name, String? avatarUrl})> _profileCache =
      {};

  String? _displayName;
  String? _avatarUrl;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void didUpdateWidget(covariant InboxChatTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat.otherProfileId != widget.chat.otherProfileId) {
      _loadProfile();
    }
  }

  Future<void> _loadProfile() async {
    if (widget.chat.isGroup) return;
    final uid = widget.chat.otherProfileId;
    final cached = _profileCache[uid];
    if (cached != null) {
      _displayName = cached.name;
      _avatarUrl = cached.avatarUrl;
      return;
    }
    try {
      final row = await LocalDb.instance.getUserProfile(uid);
      if (row == null) return;
      final name = (row['name'] as String?)?.trim();
      final avatarUrl = row['avatar_url'] as String?;
      AvatarUrlResolver.seed(widget.chat.otherUsername, avatarUrl);
      _profileCache[uid] = (
        name: (name != null && name.isNotEmpty) ? name : null,
        avatarUrl: avatarUrl,
      );
      if (mounted) {
        setState(() {
          _displayName = _profileCache[uid]!.name;
          _avatarUrl = _profileCache[uid]!.avatarUrl;
        });
      }
    } catch (_) {}
  }

  String _formatSubtitleTimestamp(DateTime? dt) {
    if (dt == null) return '';
    final now = DateTime.now();
    final diff = now.difference(dt.toLocal());

    if (diff.inMinutes < 1) return 'now';
    if (diff.inHours < 1) return '${diff.inMinutes}m';
    if (diff.inDays < 1) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${diff.inDays ~/ 7}w';
  }

  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    final isDark = widget.isDark;
    final hasUnread = chat.unreadCount > 0;
    final isRequestSent = chat.requestStatus == 'pending' &&
        chat.initiatedById == widget.currentUserId;
    final preview = Message.formatPreview(chat.lastMessagePreview);
    final timestamp = _formatSubtitleTimestamp(chat.lastMessageAt);

    final peerSeenAt = chat.peerSeenAt;
    final lastMessageAt = chat.lastMessageAt;
    final isSeen = !hasUnread &&
        !isRequestSent &&
        chat.lastMessageIsMine &&
        peerSeenAt != null &&
        (lastMessageAt == null || !peerSeenAt.isBefore(lastMessageAt));

    final String rawSubtitle;
    var appendTimestamp = true;
    if (isRequestSent) {
      rawSubtitle = 'Request sent';
      appendTimestamp = false;
    } else if (hasUnread) {
      if (chat.unreadCount >= 4) {
        rawSubtitle = '4+ new messages';
      } else if (chat.unreadCount > 1) {
        rawSubtitle = '${chat.unreadCount} new messages';
      } else {
        rawSubtitle = (preview != null &&
                preview != 'Encrypted message' &&
                preview.isNotEmpty)
            ? preview
            : '1 new message';
      }
    } else if (isSeen) {
      rawSubtitle = chat.isGroup
          ? 'Seen by ${chat.memberCount > 0 ? chat.memberCount : 'some'} members'
          : seenStatusLabel(peerSeenAt);
      appendTimestamp = false;
    } else if (chat.lastMessageIsMine) {
      rawSubtitle = sentStatusLabel(chat.lastMessageAt);
      appendTimestamp = false;
    } else if (preview != null && preview != 'Encrypted message') {
      rawSubtitle = preview;
    } else if (chat.lastMessageAt != null) {
      rawSubtitle = 'Sent a message';
    } else if (chat.isGroup) {
      rawSubtitle =
          chat.memberCount > 0 ? '${chat.memberCount} members' : 'Group chat';
      appendTimestamp = false;
    } else {
      rawSubtitle = 'New chat';
      appendTimestamp = false;
    }

    final nameColor = isDark ? Colors.white : Colors.black;
    final previewColor = hasUnread
        ? (isDark ? Colors.white : Colors.black87)
        : Colors.grey[500]!;
    final timingColor = Colors.grey[500]!;

    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: Container(
        color: widget.isSelected
            ? cs.primaryContainer.withValues(alpha: 0.35)
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            if (chat.isGroup)
              GroupAvatar(
                groupName: chat.otherName ?? chat.otherUsername,
                avatarUrl: chat.otherAvatarUrl,
                size: 50,
              )
            else
              UserAvatar(
                username: chat.otherUsername,
                avatarUrl: _avatarUrl ?? chat.otherAvatarUrl,
                radius: 25,
              ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          chat.isGroup
                              ? (chat.otherName ?? chat.otherUsername)
                              : (_displayName ?? chat.otherUsername),
                          style: TextStyle(
                            fontSize: 14.5,
                            height: 1.2,
                            fontWeight:
                                hasUnread ? FontWeight.w600 : FontWeight.w500,
                            color: nameColor,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (chat.isPinned) ...[
                        const SizedBox(width: 5),
                        HugeIcon(
                          icon: HugeIcons.strokeRoundedPin,
                          size: 14.5,
                          color: timingColor,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 1),
                  RichText(
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    text: TextSpan(
                      style: DefaultTextStyle.of(context).style,
                      children: [
                        TextSpan(
                          text: rawSubtitle,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.2,
                            color: previewColor,
                            fontWeight:
                                hasUnread ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                        if (appendTimestamp && timestamp.isNotEmpty)
                          TextSpan(
                            text: ' · $timestamp',
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.2,
                              color: timingColor,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (chat.isMuted) ...[
              const SizedBox(width: 6),
              HugeIcon(
                icon: HugeIcons.strokeRoundedBellOff,
                size: 13,
                color: isDark ? Colors.white54 : Colors.black45,
              ),
            ],
            if (hasUnread) ...[
              const SizedBox(width: 8),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ],
            if (widget.chat.hasActiveCall) ...[
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: widget.onJoinCall ?? widget.onTap,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF34C759),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                icon: const HugeIcon(
                  icon: HugeIcons.strokeRoundedCall02,
                  size: 14,
                  color: Colors.white,
                ),
                label: const Text(
                  'Join',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
            ] else if (widget.onCameraTap != null) ...[
              const SizedBox(width: 4),
              IconButton(
                onPressed: widget.onCameraTap,
                tooltip: 'Camera',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                  minWidth: 36,
                  minHeight: 36,
                ),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedCamera01,
                  size: 22,
                  color: hasUnread
                      ? (isDark ? Colors.white : Colors.black87)
                      : (isDark ? Colors.white60 : Colors.black54),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class InboxEmptyState extends StatelessWidget {
  const InboxEmptyState({super.key, required this.onSearchTapped});
  final VoidCallback onSearchTapped;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedBubbleChat,
                size: 40,
                color: colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Your messages',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              'Search a username to start your first encrypted chat.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onSearchTapped,
              icon: const HugeIcon(icon: HugeIcons.strokeRoundedSearch01),
              label: const Text('Find people to message'),
            ),
          ],
        ),
      ),
    );
  }
}

class InboxErrorState extends StatelessWidget {
  const InboxErrorState(
      {super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedWifiOff02,
              size: 40,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 12),
            const Text("Couldn't load messages"),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
