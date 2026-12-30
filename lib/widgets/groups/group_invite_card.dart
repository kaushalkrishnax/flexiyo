import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/widgets/groups/group_avatar.dart';
import 'package:material_ui/material_ui.dart';

/// Group invite card in chat (`FYGROUPINVITE:`) matching ref `1000027043.jpg`.
/// Supports 4 variants: sent/received × joined/not-joined.
/// Description is intentionally NOT rendered inside the chat card.
class GroupInviteCard extends StatelessWidget {
  const GroupInviteCard({
    super.key,
    required this.invite,
    required this.isSentByMe,
    required this.isJoined,
    required this.onSeeChat,
    required this.onJoinGroup,
  });

  final GroupInviteRef invite;
  final bool isSentByMe;
  final bool isJoined;
  final VoidCallback onSeeChat;
  final VoidCallback onJoinGroup;

  void _showApprovalSheet(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(
          FlexiyoSpacing.s20,
          FlexiyoSpacing.s16,
          FlexiyoSpacing.s20,
          FlexiyoSpacing.s28,
        ),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(FlexiyoRadius.xl),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GroupAvatar(
              groupName: invite.name,
              avatarUrl: invite.avatarUrl,
              size: 72,
            ),
            const SizedBox(height: FlexiyoSpacing.s12),
            Text(
              invite.name,
              style: TextStyle(
                fontSize: FlexiyoText.sizeLg,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            if (invite.description != null &&
                invite.description!.trim().isNotEmpty) ...[
              const SizedBox(height: FlexiyoSpacing.s6),
              Text(
                invite.description!.trim(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: FlexiyoText.sizeXs,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: FlexiyoSpacing.s8),
            Text(
              '${invite.memberCount} members • You follow ${invite.followedCount} people',
              style: TextStyle(
                fontSize: FlexiyoText.size2xs,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: FlexiyoSpacing.s20),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  onJoinGroup();
                },
                child: const Text(
                  'Request to join',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bgColor = isSentByMe
        ? cs.surfaceContainerHighest
        : cs.surfaceContainerHigh;

    return Container(
      width: 268,
      padding: const EdgeInsets.all(FlexiyoSpacing.s14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(FlexiyoRadius.lg),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              GroupAvatar(
                groupName: invite.name,
                avatarUrl: invite.avatarUrl,
                size: 46,
              ),
              const SizedBox(width: FlexiyoSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      invite.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: FlexiyoText.sizeSm,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: FlexiyoSpacing.s2),
                    Text(
                      '${invite.memberCount} members • You follow ${invite.followedCount} people',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: FlexiyoText.size2xs,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: FlexiyoSpacing.s12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonal(
              onPressed: () {
                if (isJoined) {
                  onSeeChat();
                } else if (invite.requireApproval) {
                  _showApprovalSheet(context);
                } else {
                  onJoinGroup();
                }
              },
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(FlexiyoRadius.base),
                ),
              ),
              child: Text(
                isJoined ? 'See chat' : 'Join group chat',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
