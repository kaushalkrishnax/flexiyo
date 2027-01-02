import 'package:flexiyo/core/back_handler.dart';
import 'package:flexiyo/models/calls/call_models.dart';
import 'package:flexiyo/providers/calls/call_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/flexiyo_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

Future<void> showInviteToCallSheet(BuildContext context) {
  return showFlexiyoSheet<void>(
    context,
    spec: const FlexiyoSheetSpec(
      draggable: false,
      showHandle: false,
      backgroundColor: Colors.transparent,
    ),
    builder: (ctx) => const InviteToCallSheet(),
  );
}

class InviteToCallSheet extends ConsumerStatefulWidget {
  const InviteToCallSheet({super.key, this.onClose});

  final VoidCallback? onClose;

  @override
  ConsumerState<InviteToCallSheet> createState() => _InviteToCallSheetState();
}

class _InviteToCallSheetState extends ConsumerState<InviteToCallSheet> {
  final TextEditingController _searchController = TextEditingController();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  String _query = '';

  void _dismissSheet() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else if (mounted) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  void initState() {
    super.initState();
    BackDismissRegistry.instance.register(this, _dismissSheet);
  }

  @override
  void dispose() {
    BackDismissRegistry.instance.unregister(this);
    _sheetController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final session = ref.watch(callProvider);
    final chatsState = ref.watch(chatsProvider);
    final controller = ref.read(callProvider.notifier);

    final joinedIds = <String>{
      if (session != null) session.local.profileId,
      if (session != null) ...session.participants.map((p) => p.profileId),
      if (session != null && session.remote.profileId.isNotEmpty)
        session.remote.profileId,
    };
    final ringingIds = session?.ringingProfileIds ?? const <String>{};
    final isFull = session?.isFull ?? false;

    final friends = chatsState.chats.where((c) {
      if (c.isGroup || !c.isAvailable) return false;
      if (joinedIds.contains(c.otherProfileId)) return false;
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      final name = (c.otherName ?? '').toLowerCase();
      final username = c.otherUsername.toLowerCase();
      return name.contains(q) || username.contains(q);
    }).toList();

    return NotificationListener<DraggableScrollableNotification>(
      onNotification: (notification) {
        if (notification.extent <= 0.30) {
          if (widget.onClose != null) {
            widget.onClose!();
          } else {
            Navigator.of(context).maybePop();
          }
          return true;
        }
        return false;
      },
      child: DraggableScrollableSheet(
        controller: _sheetController,
        initialChildSize: 0.60,
        minChildSize: 0.25,
        maxChildSize: 1.0,
        snap: true,
        snapSizes: const [0.60, 1.0],
        expand: false,
        builder: (context, scrollController) {
          return Container(
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: (details) {
                    if (!_sheetController.isAttached) return;
                    final screenH = MediaQuery.sizeOf(context).height;
                    final delta = -details.delta.dy / screenH;
                    final next =
                        (_sheetController.size + delta).clamp(0.25, 1.0);
                    _sheetController.jumpTo(next);
                  },
                  onVerticalDragEnd: (_) {
                    if (!_sheetController.isAttached) return;
                    final size = _sheetController.size;
                    if (size <= 0.35) {
                      _dismissSheet();
                    } else if (size >= 0.80) {
                      _sheetController.animateTo(
                        1.0,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                      );
                    } else {
                      _sheetController.animateTo(
                        0.60,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                      );
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 6),
                    child: Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Invite people',
                        style: TextStyle(
                          color: cs.onSurface,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                        ),
                      ),
                      if (isFull)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: cs.errorContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Call full ($kMaxCallParticipants/$kMaxCallParticipants)',
                            style: TextStyle(
                              color: cs.onErrorContainer,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Container(
                    height: 40,
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        HugeIcon(
                          icon: HugeIcons.strokeRoundedSearch01,
                          size: 18,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            onChanged: (v) => setState(() => _query = v.trim()),
                            style: TextStyle(color: cs.onSurface, fontSize: 14),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Search friends',
                              hintStyle: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 14,
                              ),
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Text(
                    'Suggested',
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  child: friends.isEmpty
                      ? Center(
                          child: Text(
                            'No mutual friends available',
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 14,
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: scrollController,
                          padding: const EdgeInsets.only(bottom: 24),
                          itemCount: friends.length,
                          itemBuilder: (context, index) {
                            final friend = friends[index];
                            final isRinging =
                                ringingIds.contains(friend.otherProfileId);
                            final displayName =
                                (friend.otherName?.trim().isNotEmpty == true)
                                    ? friend.otherName!.trim()
                                    : friend.otherUsername;
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 4,
                              ),
                              leading: UserAvatar(
                                username: friend.otherUsername,
                                avatarUrl: friend.otherAvatarUrl,
                                radius: 22,
                              ),
                              title: Text(
                                displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: cs.onSurface,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                '@${friend.otherUsername}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 13,
                                ),
                              ),
                              trailing: FilledButton(
                                onPressed: (!isRinging && isFull)
                                    ? null
                                    : () {
                                        if (isRinging) {
                                          controller.cancelInvite(
                                            inviteeProfileId:
                                                friend.otherProfileId,
                                            inviteChatId: friend.id,
                                          );
                                        } else {
                                          controller.inviteToCall(
                                            inviteeProfileId:
                                                friend.otherProfileId,
                                            inviteChatId: friend.id,
                                          );
                                        }
                                      },
                                style: FilledButton.styleFrom(
                                  backgroundColor: isRinging
                                      ? cs.surfaceContainerHighest
                                      : cs.primary,
                                  foregroundColor:
                                      isRinging ? cs.onSurface : cs.onPrimary,
                                  minimumSize: const Size(76, 36),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                ),
                                child: Text(
                                  isRinging ? 'Undo' : 'Call',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
