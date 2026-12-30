import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/screens/groups/group_add_people_screen.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/widgets/common/compact_profile_item.dart';
import 'package:flexiyo/widgets/common/flexiyo_action_button.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// People screen matching ref `1000027040.jpg`.
class GroupPeopleScreen extends StatefulWidget {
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
  State<GroupPeopleScreen> createState() => _GroupPeopleScreenState();
}

class _GroupPeopleScreenState extends State<GroupPeopleScreen> {
  late GroupDetail _group = widget.group;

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

  Future<void> _showMemberActions(BuildContext anchorCtx, GroupMember member) async {
    final isAdmin = member.role == GroupRole.admin;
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
        const FlexiyoContextMenuItem(
          id: 'restrict',
          label: 'Restrict',
          icon: HugeIcons.strokeRoundedUserBlock01,
        ),
        const FlexiyoContextMenuItem(
          id: 'block',
          label: 'Block',
          icon: HugeIcons.strokeRoundedCircleSlash2,
        ),
      ],
    );
    if (!mounted || action == null) return;
    try {
      if (action == 'remove') {
        await widget.groupApi.removeOrLeaveMember(_group.id, member.profileId);
      } else if (action == 'make_admin') {
        await widget.groupApi.updateMemberRole(_group.id, member.profileId, 'admin');
      } else if (action == 'remove_admin') {
        await widget.groupApi.updateMemberRole(_group.id, member.profileId, 'rookie');
      } else if (action == 'restrict') {
        await widget.groupApi.updateUserState(
          _group.id,
          isRestricted: !_group.state.isRestricted,
        );
      } else if (action == 'block') {
        await widget.groupApi.updateUserState(
          _group.id,
          isBlocked: !_group.state.isBlocked,
        );
      }
      final updated = await widget.groupApi.getGroup(_group.id);
      if (mounted) {
        setState(() => _group = updated);
        final label = switch (action) {
          'remove' => 'Removed @${member.username}',
          'make_admin' => '@${member.username} is now an admin',
          'remove_admin' => 'Removed @${member.username} as admin',
          'restrict' => 'Updated restrict setting',
          'block' => 'Updated block setting',
          _ => 'Updated',
        };
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(label)));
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
        .where((m) => m.profileId != widget.myProfileId && m.isFollowing)
        .toList();
    final others = active
        .where((m) => m.profileId != widget.myProfileId && !m.isFollowing)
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
            onChanged: _group.myRole == GroupRole.admin ? _toggleApproval : null,
            title: Text(
              'Require approval to join',
              style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w600),
            ),
          ),
          if (me.isNotEmpty) ...[
            _sectionHeader(cs, 'You'),
            _memberTile(cs, me.first, trailing: const SizedBox.shrink()),
          ],
          _sectionHeader(
            cs,
            'Following (${following.length})',
            actionLabel: 'See all',
          ),
          for (final m in following)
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
                      onPressed: () {},
                      minWidth: 82,
                    ),
                  ],
                ),
              ),
            ),
          _sectionHeader(
            cs,
            'Others (${others.length})',
            actionLabel: 'Follow all',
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
                    FlexiyoActionButton.primary(
                      label: 'Follow',
                      onPressed: () {},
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

  Widget _sectionHeader(ColorScheme cs, String title, {String? actionLabel}) {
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
            Text(
              actionLabel,
              style: TextStyle(
                color: cs.primary,
                fontWeight: FontWeight.w600,
                fontSize: FlexiyoText.sizeXs,
              ),
            ),
        ],
      ),
    );
  }

  Widget _memberTile(ColorScheme cs, GroupMember m, {required Widget trailing}) {
    return CompactProfileItem(
      username: m.username,
      displayName: m.displayName,
      subtitle: m.role == GroupRole.admin ? 'Admin • ${m.username}' : m.username,
      avatarUrl: m.avatarUrl,
      avatarRadius: 23,
      actions: [trailing],
    );
  }
}
