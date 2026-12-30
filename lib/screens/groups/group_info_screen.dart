import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/screens/groups/group_add_people_screen.dart';
import 'package:flexiyo/screens/groups/group_invite_link_screen.dart';
import 'package:flexiyo/screens/groups/group_nicknames_screen.dart';
import 'package:flexiyo/screens/groups/group_people_screen.dart';
import 'package:flexiyo/screens/groups/group_privacy_safety_screen.dart';
import 'package:flexiyo/screens/groups/new_group_chat_screen.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// Group Chat Preview / Details Page matching ref `1000027038.jpg`.
/// Intentionally omits `Chat controls`.
class GroupInfoScreen extends StatefulWidget {
  const GroupInfoScreen({
    super.key,
    required this.group,
    required this.myProfileId,
    required this.groupApi,
    required this.onLeftGroup,
    required this.onReportGroup,
    this.onGroupCreated,
    this.onSendInviteToChat,
  });

  final GroupDetail group;
  final String myProfileId;
  final GroupApiService groupApi;
  final VoidCallback onLeftGroup;
  final VoidCallback onReportGroup;
  final void Function(GroupDetail group)? onGroupCreated;
  final void Function(GroupInviteRef invite)? onSendInviteToChat;

  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen>
    with SingleTickerProviderStateMixin {
  late GroupDetail _group = widget.group;
  late final TabController _tabController = TabController(length: 2, vsync: this);
  final GlobalKey _optionsKey = GlobalKey();

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final updated = await widget.groupApi.getGroup(_group.id);
      if (mounted) setState(() => _group = updated);
    } catch (_) {}
  }

  Future<void> _toggleMute() async {
    final next = !_group.state.isMuted;
    setState(() {
      _group = _group.copyWith(state: _group.state.copyWith(isMuted: next));
    });
    try {
      final state = await widget.groupApi.updateUserState(_group.id, isMuted: next);
      if (mounted) setState(() => _group = _group.copyWith(state: state));
    } catch (_) {}
  }

  Future<void> _showOptionsMenu() async {
    final anchorContext = _optionsKey.currentContext ?? context;
    final action = await showFlexiyoContextMenu(
      context: context,
      anchor: FlexiyoContextMenuAnchor.fromContext(anchorContext),
      align: FlexiyoContextMenuAlign.right,
      items: const [
        FlexiyoContextMenuItem(
          id: 'leave',
          label: 'Leave',
          icon: HugeIcons.strokeRoundedLogout02,
          destructive: true,
        ),
        FlexiyoContextMenuItem(
          id: 'restrict',
          label: 'Restrict',
          icon: HugeIcons.strokeRoundedUserBlock01,
        ),
        FlexiyoContextMenuItem(
          id: 'block',
          label: 'Block',
          icon: HugeIcons.strokeRoundedCancelCircle,
        ),
        FlexiyoContextMenuItem(
          id: 'report',
          label: 'Report',
          icon: HugeIcons.strokeRoundedAlert02,
          destructive: true,
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'leave':
        await widget.groupApi.removeOrLeaveMember(_group.id, widget.myProfileId);
        if (mounted) widget.onLeftGroup();
      case 'restrict':
        final state = await widget.groupApi.updateUserState(
          _group.id,
          isRestricted: !_group.state.isRestricted,
        );
        if (mounted) setState(() => _group = _group.copyWith(state: state));
      case 'block':
        final state = await widget.groupApi.updateUserState(
          _group.id,
          isBlocked: !_group.state.isBlocked,
        );
        if (mounted) setState(() => _group = _group.copyWith(state: state));
      case 'report':
        widget.onReportGroup();
    }
  }

  Future<void> _openEditNameDialog() async {
    final nameCtrl = TextEditingController(text: _group.name);
    final descCtrl = TextEditingController(text: _group.description ?? '');
    final saved = await showAppPopup<bool>(
      context: context,
      builder: (ctx) => AppPopup(
        title: 'Change name and image',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                maxLength: 64,
                decoration: const InputDecoration(labelText: 'Group name'),
              ),
              const SizedBox(height: FlexiyoSpacing.s8),
              TextField(
                controller: descCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Short description (20 words max)',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true && mounted) {
      try {
        final updated = await widget.groupApi.updateGroup(
          _group.id,
          name: nameCtrl.text.trim(),
          description: descCtrl.text.trim(),
        );
        if (mounted) setState(() => _group = updated);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not update group: $e')),
          );
        }
      }
    }
    nameCtrl.dispose();
    descCtrl.dispose();
  }

  String _peoplePreviewText() {
    final handles = _group.members
        .where((m) => m.status == 'active')
        .take(2)
        .map((m) => m.username)
        .toList();
    final remaining = (_group.memberCount - handles.length).clamp(0, 999);
    if (remaining == 0) return handles.join(', ');
    return '${handles.join(', ')} and $remaining others';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(backgroundColor: cs.surface, elevation: 0),
      body: NestedScrollView(
        headerSliverBuilder: (context, innerBoxIsScrolled) => [
          SliverToBoxAdapter(
            child: Column(
              children: [
                const SizedBox(height: FlexiyoSpacing.s8),
                UserAvatar(
                  username: _group.name,
                  avatarUrl: _group.avatarUrl,
                  radius: 44,
                ),
                const SizedBox(height: FlexiyoSpacing.s14),
                Text(
                  _group.name,
                  style: TextStyle(
                    fontSize: FlexiyoText.sizeXl,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: FlexiyoSpacing.s4),
                GestureDetector(
                  onTap: _openEditNameDialog,
                  child: Text(
                    'Change name and image',
                    style: TextStyle(
                      fontSize: FlexiyoText.sizeXs,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
                    ),
                  ),
                ),
                const SizedBox(height: FlexiyoSpacing.s20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _ActionButton(
                        icon: HugeIcons.strokeRoundedUserAdd01,
                        label: 'Add',
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => GroupAddPeopleScreen(
                                group: _group,
                                groupApi: widget.groupApi,
                              ),
                            ),
                          );
                          await _refresh();
                        },
                      ),
                      _ActionButton(
                        icon: HugeIcons.strokeRoundedSearch01,
                        label: 'Search',
                        enabled: false,
                        onTap: () {},
                      ),
                      _ActionButton(
                        icon: _group.state.isMuted
                            ? HugeIcons.strokeRoundedNotificationOff01
                            : HugeIcons.strokeRoundedNotification03,
                        label: _group.state.isMuted ? 'Unmute' : 'Mute',
                        onTap: _toggleMute,
                      ),
                      Container(
                        key: _optionsKey,
                        child: _ActionButton(
                          icon: HugeIcons.strokeRoundedMoreHorizontal,
                          label: 'Options',
                          onTap: _showOptionsMenu,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: FlexiyoSpacing.s18),
                // Customize (disabled)
                Opacity(
                  opacity: 0.45,
                  child: ListTile(
                    enabled: false,
                    leading: CircleAvatar(
                      radius: 14,
                      backgroundColor: cs.surfaceContainerHighest,
                    ),
                    title: Text('Customize', style: TextStyle(color: cs.onSurface)),
                    subtitle: Text(
                      'Theme and font',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                ),
                ListTile(
                  leading: HugeIcon(
                    icon: HugeIcons.strokeRoundedLink01,
                    color: cs.onSurface,
                    size: 22,
                  ),
                  title: Text('Invite link', style: TextStyle(color: cs.onSurface)),
                  subtitle: Text(
                    _group.inviteUrl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => GroupInviteLinkScreen(
                          group: _group,
                          groupApi: widget.groupApi,
                          onSendInFlexiyo: widget.onSendInviteToChat,
                        ),
                      ),
                    );
                    await _refresh();
                  },
                ),
                ListTile(
                  leading: HugeIcon(
                    icon: HugeIcons.strokeRoundedUserGroup,
                    color: cs.onSurface,
                    size: 22,
                  ),
                  title: Text('People', style: TextStyle(color: cs.onSurface)),
                  subtitle: Text(
                    _peoplePreviewText(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => GroupPeopleScreen(
                          group: _group,
                          myProfileId: widget.myProfileId,
                          groupApi: widget.groupApi,
                        ),
                      ),
                    );
                    await _refresh();
                  },
                ),
                ListTile(
                  leading: HugeIcon(
                    icon: HugeIcons.strokeRoundedLockPassword,
                    color: cs.onSurface,
                    size: 22,
                  ),
                  title: Text('Privacy & safety', style: TextStyle(color: cs.onSurface)),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => GroupPrivacySafetyScreen(
                          group: _group,
                          groupApi: widget.groupApi,
                          onReport: widget.onReportGroup,
                        ),
                      ),
                    );
                    await _refresh();
                  },
                ),
                ListTile(
                  leading: HugeIcon(
                    icon: HugeIcons.strokeRoundedUserEdit01,
                    color: cs.onSurface,
                    size: 22,
                  ),
                  title: Text('Nicknames', style: TextStyle(color: cs.onSurface)),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => GroupNicknamesScreen(
                          group: _group,
                          myProfileId: widget.myProfileId,
                          groupApi: widget.groupApi,
                        ),
                      ),
                    );
                    await _refresh();
                  },
                ),
                ListTile(
                  leading: HugeIcon(
                    icon: HugeIcons.strokeRoundedUserAdd02,
                    color: cs.onSurface,
                    size: 22,
                  ),
                  title: Text(
                    'Create a new group chat',
                    style: TextStyle(color: cs.onSurface),
                  ),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => NewGroupChatScreen(
                          groupApi: widget.groupApi,
                          onGroupCreated: widget.onGroupCreated ?? (_) {},
                        ),
                      ),
                    );
                  },
                ),
                TabBar(
                  controller: _tabController,
                  indicatorColor: cs.onSurface,
                  labelColor: cs.onSurface,
                  unselectedLabelColor: cs.onSurfaceVariant,
                  tabs: const [
                    Tab(icon: HugeIcon(icon: HugeIcons.strokeRoundedImage02, size: 22)),
                    Tab(icon: HugeIcon(icon: HugeIcons.strokeRoundedLink01, size: 22)),
                  ],
                ),
              ],
            ),
          ),
        ],
        body: TabBarView(
          controller: _tabController,
          children: [
            Center(
              child: Text(
                'Shared media will appear here',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
            Center(
              child: Text(
                'Shared links will appear here',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.enabled = true,
  });

  final List<List<dynamic>> icon;
  final String label;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = enabled ? cs.onSurface : cs.onSurfaceVariant.withValues(alpha: 0.45);
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(FlexiyoRadius.base),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: FlexiyoSpacing.s10,
          vertical: FlexiyoSpacing.s8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(icon: icon, color: color, size: 24),
            const SizedBox(height: FlexiyoSpacing.s6),
            Text(
              label,
              style: TextStyle(
                fontSize: FlexiyoText.size2xs,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
