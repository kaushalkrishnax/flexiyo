import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/screens/groups/group_add_people_screen.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/widgets/common/compact_profile_item.dart';
import 'package:flexiyo/widgets/common/flexiyo_action_button.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// People screen matching ref `1000027040.jpg`.
class GroupPeopleScreen extends ConsumerStatefulWidget {
  const GroupPeopleScreen({
    super.key,
    required this.group,
    required this.myProfileId,
    required this.groupApi,
  });

  final GroupDetail group;
  final String myProfileId;
  final GroupApiService groupApi;

  @override
  ConsumerState<GroupPeopleScreen> createState() => _GroupPeopleScreenState();
}

class _GroupPeopleScreenState extends ConsumerState<GroupPeopleScreen> {
  late GroupDetail _group = widget.group;
  final Set<String> _busyIds = {};
  final Set<String> _followedIds = {};
  final Set<String> _requestedIds = {};

  bool _isFollowingMember(GroupMember m) =>
      m.isFollowing || _followedIds.contains(m.profileId);

  Future<void> _messageMember(GroupMember m) async {
    if (_busyIds.contains(m.profileId)) return;
    setState(() => _busyIds.add(m.profileId));
    try {
      final chatsState = ref.read(chatsProvider);
      final existing = [
        ...chatsState.chats,
        ...chatsState.restrictedChats,
        ...chatsState.blockedChats,
      ].where((c) => c.otherProfileId == m.profileId).firstOrNull;
      final conv = existing ??
          await ref.read(apiServiceProvider).createChatWithProfile(m.profileId);
      if (existing == null) {
        await ref.read(chatsProvider.notifier).upsertChat(conv);
      }
      if (mounted) context.push('/c/${conv.id}');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open chat: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(m.profileId));
    }
  }

  Future<void> _followMember(GroupMember m) async {
    if (_busyIds.contains(m.profileId)) return;
    setState(() => _busyIds.add(m.profileId));
    try {
      final res = await ref.read(apiServiceProvider).followProfile(m.profileId);
      final status = (res['status'] as String?) ?? 'following';
      if (!mounted) return;
      setState(() {
        if (status == 'requested' || status == 'pending') {
          _requestedIds.add(m.profileId);
        } else {
          _followedIds.add(m.profileId);
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not follow @${m.username}: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(m.profileId));
    }
  }

  void _openAllFollowing(List<GroupMember> following) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _GroupFollowingScreen(
          members: following,
          onMessage: _messageMember,
          onShowActions: _showMemberActions,
        ),
      ),
    );
  }

  Future<void> _toggleApproval(bool value) async {
    setState(() => _group = _group.copyWith(requireApproval: value));
    try {
      final updated = await widget.groupApi.updateGroup(
        _group.id,
        requireApproval: value,
      );
      if (mounted) setState(() => _group = updated);
    } catch (_) {}
  }

  Future<void> _showMemberActions(
      BuildContext anchorCtx, GroupMember member) async {
    final isAdmin = member.role == GroupRole.admin;
    final chatsState = ref.read(chatsProvider);
    final isRestricted = chatsState.restrictedChats
        .any((c) => c.otherProfileId == member.profileId);
    final isBlocked = chatsState.blockedChats
        .any((c) => c.otherProfileId == member.profileId);
    final cs = Theme.of(context).colorScheme;
    final action = await showFlexiyoContextMenu(
      context: context,
      anchor: FlexiyoContextMenuAnchor.fromContext(anchorCtx),
      align: FlexiyoContextMenuAlign.right,
      header: Text(
        member.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: cs.onSurfaceVariant,
          fontSize: FlexiyoText.sizeXs,
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.none,
        ),
      ),
      items: [
        const FlexiyoContextMenuItem(
          id: 'remove',
          label: 'Remove user',
          icon: HugeIcons.strokeRoundedUserMinus01,
        ),
        FlexiyoContextMenuItem(
          id: isAdmin ? 'remove_admin' : 'make_admin',
          label: isAdmin ? 'Remove as admin' : 'Make admin',
          icon: HugeIcons.strokeRoundedSecurityCheck,
        ),
        FlexiyoContextMenuItem(
          id: 'restrict',
          label: isRestricted ? 'Unrestrict' : 'Restrict',
          icon: HugeIcons.strokeRoundedUserBlock01,
        ),
        FlexiyoContextMenuItem(
          id: 'block',
          label: isBlocked ? 'Unblock' : 'Block',
          icon: HugeIcons.strokeRoundedCircleSlash2,
        ),
      ],
    );
    if (!mounted || action == null) return;
    try {
      if (action == 'remove') {
        await widget.groupApi.removeOrLeaveMember(_group.id, member.profileId);
        final updated = await widget.groupApi.getGroup(_group.id);
        if (mounted) setState(() => _group = updated);
      } else if (action == 'make_admin') {
        await widget.groupApi
            .updateMemberRole(_group.id, member.profileId, 'admin');
        final updated = await widget.groupApi.getGroup(_group.id);
        if (mounted) setState(() => _group = updated);
      } else if (action == 'remove_admin') {
        await widget.groupApi
            .updateMemberRole(_group.id, member.profileId, 'rookie');
        final updated = await widget.groupApi.getGroup(_group.id);
        if (mounted) setState(() => _group = updated);
      } else if (action == 'restrict' || action == 'block') {
        final existing = [
          ...chatsState.chats,
          ...chatsState.restrictedChats,
          ...chatsState.blockedChats,
        ].where((c) => c.otherProfileId == member.profileId).firstOrNull;
        final conv = existing ??
            await ref
                .read(apiServiceProvider)
                .createChatWithProfile(member.profileId);
        if (existing == null) {
          await ref.read(chatsProvider.notifier).upsertChat(conv);
        }
        if (action == 'restrict') {
          await ref
              .read(chatsProvider.notifier)
              .setRestricted(conv.id, !isRestricted, fallback: conv);
        } else {
          await ref
              .read(chatsProvider.notifier)
              .setBlocked(conv.id, !isBlocked, fallback: conv);
        }
      }
      if (mounted) {
        final label = switch (action) {
          'remove' => 'Removed @${member.username}',
          'make_admin' => '@${member.username} is now an admin',
          'remove_admin' => 'Removed @${member.username} as admin',
          'restrict' => isRestricted
              ? 'Unrestricted @${member.username}'
              : 'Restricted @${member.username}',
          'block' => isBlocked
              ? 'Unblocked @${member.username}'
              : 'Blocked @${member.username}',
          _ => 'Updated',
        };
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(label)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Action failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = _group.members.where((m) => m.status == 'active').toList();
    final me = active.where((m) => m.profileId == widget.myProfileId).toList();
    final following = active
        .where(
            (m) => m.profileId != widget.myProfileId && _isFollowingMember(m))
        .toList();
    final visibleFollowing = following.take(3).toList();
    final others = active
        .where(
            (m) => m.profileId != widget.myProfileId && !_isFollowingMember(m))
        .toList();

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        title: Text(
          'People',
          style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Add people',
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => GroupAddPeopleScreen(
                    group: _group,
                    groupApi: widget.groupApi,
                  ),
                ),
              );
              final updated = await widget.groupApi.getGroup(_group.id);
              if (mounted) setState(() => _group = updated);
            },
            icon: HugeIcon(
              icon: HugeIcons.strokeRoundedUserAdd01,
              color: cs.onSurface,
              size: 22,
            ),
          ),
        ],
      ),
      body: ListView(
        children: [
          SwitchListTile(
            value: _group.requireApproval,
            onChanged:
                _group.myRole == GroupRole.admin ? _toggleApproval : null,
            title: Text(
              'Require approval to join',
              style:
                  TextStyle(color: cs.onSurface, fontWeight: FontWeight.w600),
            ),
          ),
          if (me.isNotEmpty) ...[
            _sectionHeader(cs, 'You'),
            _memberTile(cs, me.first, trailing: const SizedBox.shrink()),
          ],
          _sectionHeader(
            cs,
            'Following (${following.length})',
            actionLabel: following.length > 3 ? 'See all' : null,
            onActionTap: following.length > 3
                ? () => _openAllFollowing(following)
                : null,
          ),
          for (final m in visibleFollowing)
            Builder(
              builder: (ctx) => _memberTile(
                cs,
                m,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Builder(
                      builder: (btnCtx) => IconButton(
                        onPressed: () => _showMemberActions(btnCtx, m),
                        icon: HugeIcon(
                          icon: HugeIcons.strokeRoundedMoreVertical,
                          color: cs.onSurfaceVariant,
                          size: 20,
                        ),
                      ),
                    ),
                    FlexiyoActionButton.secondary(
                      label: 'Message',
                      onPressed: _busyIds.contains(m.profileId)
                          ? null
                          : () => _messageMember(m),
                      minWidth: 82,
                    ),
                  ],
                ),
              ),
            ),
          _sectionHeader(
            cs,
            'Others (${others.length})',
          ),
          for (final m in others)
            Builder(
              builder: (ctx) => _memberTile(
                cs,
                m,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Builder(
                      builder: (btnCtx) => IconButton(
                        onPressed: () => _showMemberActions(btnCtx, m),
                        icon: HugeIcon(
                          icon: HugeIcons.strokeRoundedMoreVertical,
                          color: cs.onSurfaceVariant,
                          size: 20,
                        ),
                      ),
                    ),
                    if (_requestedIds.contains(m.profileId))
                      FlexiyoActionButton.secondary(
                        label: 'Requested',
                        onPressed: null,
                        minWidth: 82,
                      )
                    else
                      FlexiyoActionButton.primary(
                        label: 'Follow',
                        onPressed: _busyIds.contains(m.profileId)
                            ? null
                            : () => _followMember(m),
                        minWidth: 82,
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sectionHeader(
    ColorScheme cs,
    String title, {
    String? actionLabel,
    VoidCallback? onActionTap,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        FlexiyoSpacing.s16,
        FlexiyoSpacing.s16,
        FlexiyoSpacing.s16,
        FlexiyoSpacing.s6,
      ),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              color: cs.onSurface,
              fontWeight: FontWeight.w700,
              fontSize: FlexiyoText.sizeSm,
            ),
          ),
          const Spacer(),
          if (actionLabel != null)
            GestureDetector(
              onTap: onActionTap,
              child: Text(
                actionLabel,
                style: TextStyle(
                  color: cs.primary,
                  fontWeight: FontWeight.w600,
                  fontSize: FlexiyoText.sizeXs,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _memberTile(ColorScheme cs, GroupMember m,
      {required Widget trailing}) {
    return CompactProfileItem(
      username: m.username,
      displayName: m.displayName,
      subtitle:
          m.role == GroupRole.admin ? 'Admin • ${m.username}' : m.username,
      avatarUrl: m.avatarUrl,
      avatarRadius: 23,
      actions: [trailing],
    );
  }
}

class _GroupFollowingScreen extends StatelessWidget {
  const _GroupFollowingScreen({
    required this.members,
    required this.onMessage,
    required this.onShowActions,
  });

  final List<GroupMember> members;
  final ValueChanged<GroupMember> onMessage;
  final Future<void> Function(BuildContext anchorCtx, GroupMember member)
      onShowActions;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        title: Text(
          'Following',
          style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView.builder(
        itemCount: members.length,
        itemBuilder: (context, i) {
          final m = members[i];
          return CompactProfileItem(
            username: m.username,
            displayName: m.displayName,
            subtitle: m.role == GroupRole.admin
                ? 'Admin • ${m.username}'
                : m.username,
            avatarUrl: m.avatarUrl,
            avatarRadius: 23,
            actions: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Builder(
                    builder: (btnCtx) => IconButton(
                      onPressed: () => onShowActions(btnCtx, m),
                      icon: HugeIcon(
                        icon: HugeIcons.strokeRoundedMoreVertical,
                        color: cs.onSurfaceVariant,
                        size: 20,
                      ),
                    ),
                  ),
                  FlexiyoActionButton.secondary(
                    label: 'Message',
                    onPressed: () => onMessage(m),
                    minWidth: 82,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
