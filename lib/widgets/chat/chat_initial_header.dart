import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/screens/groups/group_add_people_screen.dart';
import 'package:flexiyo/screens/groups/group_edit_info_screen.dart';
import 'package:flexiyo/screens/groups/group_invite_link_screen.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/flexiyo_gap.dart';
import 'package:flexiyo/widgets/groups/group_avatar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

/// Unified top-of-chat hero header shared by 1:1 and group chats.
/// Shown only when the chat is empty or within the initial 10 messages.
class ChatInitialHeader extends ConsumerStatefulWidget {
  const ChatInitialHeader({
    super.key,
    required this.chat,
    required this.api,
  });

  final Chat chat;
  final ApiService api;

  @override
  ConsumerState<ChatInitialHeader> createState() => _ChatInitialHeaderState();
}

class _ChatInitialHeaderState extends ConsumerState<ChatInitialHeader> {
  Future<UserProfile>? _profileFuture;
  bool _actionBusy = false;

  @override
  void initState() {
    super.initState();
    _loadProfileIfNeeded();
  }

  @override
  void didUpdateWidget(covariant ChatInitialHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat.otherProfileId != widget.chat.otherProfileId ||
        oldWidget.chat.isGroup != widget.chat.isGroup) {
      _loadProfileIfNeeded();
    }
  }

  void _loadProfileIfNeeded() {
    final hasIdentity = widget.chat.otherUsername.trim().isNotEmpty &&
        widget.chat.otherUsername != 'Unknown';
    if (!widget.chat.isGroup &&
        widget.chat.otherProfileId.isNotEmpty &&
        !hasIdentity) {
      _profileFuture = widget.api.getProfile(widget.chat.otherProfileId);
    } else {
      _profileFuture = null;
    }
  }

  Future<void> _withGroupDetail(
    Future<void> Function(GroupDetail detail, GroupApiService groupApi) action,
  ) async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      final groupApi = GroupApiService(ref.read(secureKeysProvider));
      final detail = await groupApi.getGroup(widget.chat.id);
      if (!mounted) return;
      await action(detail, groupApi);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not load group details')),
      );
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chat = widget.chat;
    final displayName = chat.otherName?.trim();
    final hasName = displayName != null && displayName.isNotEmpty;
    final handle = '@${chat.otherUsername}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        FlexiyoSpacing.s24,
        FlexiyoSpacing.s32,
        FlexiyoSpacing.s24,
        FlexiyoSpacing.s20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (chat.isGroup)
            GroupAvatar(
              groupName: hasName ? displayName : chat.otherUsername,
              avatarUrl: chat.otherAvatarUrl,
              size: 96,
            )
          else
            UserAvatar(
              username: chat.otherUsername,
              avatarUrl: chat.otherAvatarUrl,
              radius: 48,
            ),
          const SizedBox(height: FlexiyoSpacing.s14),
          if (chat.isGroup) ...[
            Text(
              hasName ? displayName : chat.otherUsername,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: FlexiyoText.sizeLg,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: FlexiyoSpacing.s4),
            GestureDetector(
              onTap: () => _withGroupDetail(
                (detail, groupApi) => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => GroupEditInfoScreen(
                      group: detail,
                      groupApi: groupApi,
                    ),
                  ),
                ),
              ),
              child: Text(
                'Change name and image',
                style: TextStyle(
                  fontSize: FlexiyoText.sizeXs,
                  fontWeight: FontWeight.w600,
                  color: cs.primary,
                ),
              ),
            ),
            const SizedBox(height: FlexiyoSpacing.s24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _EmptyAction(
                  icon: HugeIcons.strokeRoundedLink04,
                  label: 'Invite link',
                  onTap: () => _withGroupDetail(
                    (detail, groupApi) => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => GroupInviteLinkScreen(
                          group: detail,
                          groupApi: groupApi,
                        ),
                      ),
                    ),
                  ),
                ),
                _EmptyAction(
                  icon: HugeIcons.strokeRoundedUserAdd01,
                  label: 'Add people',
                  onTap: () => _withGroupDetail(
                    (detail, groupApi) => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => GroupAddPeopleScreen(
                          group: detail,
                          groupApi: groupApi,
                        ),
                      ),
                    ),
                  ),
                ),
                _EmptyAction(
                  icon: HugeIcons.strokeRoundedSent,
                  label: 'Share',
                  onTap: () => _withGroupDetail(
                    (detail, _) => SharePlus.instance.share(
                      ShareParams(text: detail.inviteUrl),
                    ),
                  ),
                ),
              ],
            ),
          ] else ...[
            if (hasName) ...[
              Text(
                displayName,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: FlexiyoText.sizeLg,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                handle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: FlexiyoText.sizeSm,
                  color: cs.onSurface,
                ),
              ),
            ] else
              Text(
                handle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: FlexiyoText.sizeLg,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
            if (_profileFuture != null)
              FutureBuilder<UserProfile>(
                future: _profileFuture,
                builder: (context, snapshot) {
                  if (!snapshot.hasData) return const SizedBox.shrink();
                  final profile = snapshot.data!;
                  final followerWord =
                      profile.followersCount == 1 ? 'follower' : 'followers';
                  return Padding(
                    padding: const EdgeInsets.only(top: FlexiyoSpacing.s6),
                    child: Text(
                      '${profile.followersCount} $followerWord · ${profile.followingCount} following',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: FlexiyoText.sizeXs,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  );
                },
              ),
            const SizedBox(height: FlexiyoSpacing.s14),
            OutlinedButton(
              onPressed: () {
                if (chat.otherUsername.isNotEmpty) {
                  context.push('/${chat.otherUsername}');
                }
              },
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.transparent,
                foregroundColor: cs.onSurface,
                side: BorderSide(color: cs.outlineVariant),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Text('View profile'),
            ),
          ],
          const SizedBox(height: FlexiyoSpacing.s16),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: FlexiyoSpacing.s12,
              vertical: 7,
            ),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(FlexiyoRadius.sm),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedLock,
                  size: 13,
                  color: cs.onSurfaceVariant,
                ),
                const FlexiyoGap.h(FlexiyoSpacing.s6),
                Flexible(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    children: [
                      Text(
                        'Messages are end-to-end encrypted. Check your ',
                        style: TextStyle(
                          fontSize: FlexiyoText.size2xs,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      InkWell(
                        onTap: () => context.push('/settings/vault/passphrase'),
                        child: Text(
                          'key vaults',
                          style: TextStyle(
                            fontSize: FlexiyoText.size2xs,
                            color: cs.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        ' now.',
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
          ),
        ],
      ),
    );
  }
}

class _EmptyAction extends StatelessWidget {
  const _EmptyAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(FlexiyoRadius.base),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: FlexiyoSpacing.s8,
          vertical: FlexiyoSpacing.s6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(icon: icon, color: cs.onSurface, size: 24),
            const SizedBox(height: FlexiyoSpacing.s6),
            Text(
              label,
              style: TextStyle(
                fontSize: FlexiyoText.size2xs,
                color: cs.onSurface,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
