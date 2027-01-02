import 'dart:typed_data';

import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/screens/groups/group_add_people_screen.dart';
import 'package:flexiyo/screens/groups/group_edit_info_screen.dart';
import 'package:flexiyo/screens/groups/group_invite_link_screen.dart';
import 'package:flexiyo/screens/groups/group_nicknames_screen.dart';
import 'package:flexiyo/screens/groups/group_people_screen.dart';
import 'package:flexiyo/screens/groups/group_privacy_safety_screen.dart';
import 'package:flexiyo/screens/groups/new_group_chat_screen.dart';
import 'package:flexiyo/screens/media/media_viewer_screen.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/services/link_preview_service.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/chat/app_popup_menu.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/external_link_dialog.dart';
import 'package:flexiyo/widgets/groups/group_avatar.dart';
import 'package:flexiyo/widgets/media/cached_network_image.dart';
import 'package:flexiyo/widgets/safety/report_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class ChatInfoScreen extends ConsumerStatefulWidget {
  const ChatInfoScreen({
    super.key,
    required this.chatId,
    this.group,
    this.myProfileId,
    this.groupApi,
    this.onLeftGroup,
    this.onGroupCreated,
  });

  factory ChatInfoScreen.forGroup({
    Key? key,
    required GroupDetail group,
    required String myProfileId,
    required GroupApiService groupApi,
    VoidCallback? onLeftGroup,
    void Function(GroupDetail group)? onGroupCreated,
  }) =>
      ChatInfoScreen(
        key: key,
        chatId: group.id,
        group: group,
        myProfileId: myProfileId,
        groupApi: groupApi,
        onLeftGroup: onLeftGroup,
        onGroupCreated: onGroupCreated,
      );

  final String chatId;
  final GroupDetail? group;
  final String? myProfileId;
  final GroupApiService? groupApi;
  final VoidCallback? onLeftGroup;
  final void Function(GroupDetail group)? onGroupCreated;

  @override
  ConsumerState<ChatInfoScreen> createState() => _ChatInfoScreenState();
}

class _ChatInfoScreenState extends ConsumerState<ChatInfoScreen> {
  int _activeTab = 0;
  List<Message> _messages = const [];
  bool _loadingMessages = true;
  final GlobalKey _optionsKey = GlobalKey();
  late GroupDetail? _group = widget.group;

  bool get _isGroup => _group != null && widget.groupApi != null;

  @override
  void initState() {
    super.initState();
    _loadMessages();
  }

  Future<void> _loadMessages() async {
    try {
      final rows = await LocalDb.instance.getMessages(
        widget.chatId,
        limit: 300,
      );
      final list = rows.map(Message.fromDbJson).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (!mounted) return;
      setState(() {
        _messages = list;
        _loadingMessages = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMessages = false);
    }
  }

  String _timerSubtitle(int seconds) {
    return switch (seconds) {
      0 => 'Off',
      3600 => 'After 1 hour',
      21600 => 'After 6 hours',
      86400 => 'After 24 hours',
      604800 => 'After 7 days',
      _ => 'After reading',
    };
  }

  Future<void> _openDisappearingPicker(Chat conv) async {
    final seconds = await AppPopupMenu.showDisappearingTimerPicker(
      context,
      currentSeconds: conv.disappearingTimer,
    );
    if (seconds == null || !mounted) return;
    try {
      await ref
          .read(chatsProvider.notifier)
          .updateDisappearingTimer(conv.id, seconds);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update timer: $e')),
      );
    }
  }

  Future<void> _openOptionsMenu(Chat conv, {required bool isBlocked}) async {
    final anchorCtx = _optionsKey.currentContext ?? context;
    final anchor = FlexiyoContextMenuAnchor.fromContext(anchorCtx);

    final selected = await showFlexiyoContextMenu(
      context: context,
      anchor: anchor,
      align: FlexiyoContextMenuAlign.right,
      items: [
        FlexiyoContextMenuItem(
          id: 'restrict',
          label: conv.isRestricted ? 'Unrestrict' : 'Restrict',
          icon: HugeIcons.strokeRoundedUserBlock01,
        ),
        FlexiyoContextMenuItem(
          id: 'block',
          label: isBlocked ? 'Unblock' : 'Block',
          icon: HugeIcons.strokeRoundedCircleSlash2,
        ),
        const FlexiyoContextMenuItem(
          id: 'report',
          label: 'Report',
          icon: HugeIcons.strokeRoundedMessageSquareWarning,
          destructive: true,
        ),
      ],
    );
    if (!mounted || selected == null) return;

    switch (selected) {
      case 'restrict':
        try {
          await ref
              .read(chatsProvider.notifier)
              .setRestricted(conv.id, !conv.isRestricted, fallback: conv);
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Failed to update restriction: $e')),
            );
          }
        }
      case 'block':
        try {
          await ref
              .read(chatsProvider.notifier)
              .setBlocked(conv.id, !isBlocked, fallback: conv);
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Failed to update block status: $e')),
            );
          }
        }
      case 'report':
        final recentMessages = _messages
            .where((m) => !m.isUnsent && !m.isLocallyDeleted)
            .take(20)
            .map(
              (m) => {
                'id': m.id,
                'senderId': m.senderId,
                'text': m.decryptedText ?? '',
                'createdAt': m.createdAt.millisecondsSinceEpoch,
              },
            )
            .toList();
        await showReportSheet(
          context,
          ref: ref,
          targetType: ReportTargetType.chat,
          targetId: conv.id,
          targetLabel: '@${conv.otherUsername}',
          reportContext:
              recentMessages.isNotEmpty ? {'messages': recentMessages} : null,
        );
    }
  }

  Future<void> _openGroupOptionsMenu(GroupDetail g) async {
    final anchorCtx = _optionsKey.currentContext ?? context;
    final anchor = FlexiyoContextMenuAnchor.fromContext(anchorCtx);
    final selected = await showFlexiyoContextMenu(
      context: context,
      anchor: anchor,
      align: FlexiyoContextMenuAlign.right,
      items: [
        const FlexiyoContextMenuItem(
          id: 'leave',
          label: 'Leave',
          icon: HugeIcons.strokeRoundedLogout02,
          destructive: true,
        ),
        FlexiyoContextMenuItem(
          id: 'restrict',
          label: g.state.isRestricted ? 'Unrestrict' : 'Restrict',
          icon: HugeIcons.strokeRoundedUserBlock01,
        ),
        FlexiyoContextMenuItem(
          id: 'block',
          label: g.state.isBlocked ? 'Unblock' : 'Block',
          icon: HugeIcons.strokeRoundedCircleSlash2,
        ),
        const FlexiyoContextMenuItem(
          id: 'report',
          label: 'Report',
          icon: HugeIcons.strokeRoundedMessageSquareWarning,
          destructive: true,
        ),
      ],
    );
    if (!mounted || selected == null) return;
    final api = widget.groupApi!;
    final myPid = widget.myProfileId ?? '';
    switch (selected) {
      case 'leave':
        final confirmed = await showAppPopup<bool>(
          context: context,
          maxWidth: 380,
          builder: (ctx) => AppPopup(
            title: 'Leave group chat?',
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Leave'),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'You won\'t receive new messages from ${g.name} unless someone adds you back.',
                style: const TextStyle(height: 1.45),
              ),
            ),
          ),
        );
        if (confirmed != true || !mounted) return;
        await api.removeOrLeaveMember(g.id, myPid);
        if (mounted) widget.onLeftGroup?.call();
      case 'restrict':
        final state = await api.updateUserState(
          g.id,
          isRestricted: !g.state.isRestricted,
        );
        if (mounted) setState(() => _group = g.copyWith(state: state));
      case 'block':
        final state = await api.updateUserState(
          g.id,
          isBlocked: !g.state.isBlocked,
        );
        if (mounted) setState(() => _group = g.copyWith(state: state));
      case 'report':
        await showReportSheet(
          context,
          ref: ref,
          targetType: ReportTargetType.chat,
          targetId: g.id,
          targetLabel: g.name,
        );
    }
  }

  Widget _buildGroupBody(BuildContext context) {
    final g = _group!;
    final api = widget.groupApi!;
    final myPid = widget.myProfileId ?? '';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final fgColor = cs.onSurface;
    final mutedColor = cs.onSurfaceVariant;
    final handles = g.members
        .where((m) => m.status == 'active')
        .take(2)
        .map((m) => m.username)
        .toList();
    final rem = (g.memberCount - handles.length).clamp(0, 999);
    final peopleSub =
        rem == 0 ? handles.join(', ') : '${handles.join(', ')} and $rem others';

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft02,
            color: fgColor,
            size: 24,
          ),
          onPressed: () => Navigator.of(context).pop(_group),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            children: [
              const SizedBox(height: 6),
              Center(
                child: GroupAvatar.fromDetail(g, size: 88),
              ),
              const SizedBox(height: 12),
              Center(
                child: Text(
                  g.name,
                  style: TextStyle(
                    color: fgColor,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Center(
                child: GestureDetector(
                  onTap: () async {
                    final updated =
                        await Navigator.of(context).push<GroupDetail>(
                      MaterialPageRoute<GroupDetail>(
                        builder: (_) => GroupEditInfoScreen(
                          group: g,
                          groupApi: api,
                        ),
                      ),
                    );
                    if (updated != null && mounted) {
                      setState(() => _group = updated);
                    }
                  },
                  child: Text(
                    'Change name and image',
                    style: TextStyle(
                      color: cs.primary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 300),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _QuickAction(
                        icon: HugeIcons.strokeRoundedUserAdd01,
                        label: 'Add',
                        color: fgColor,
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => GroupAddPeopleScreen(
                                group: g,
                                groupApi: api,
                              ),
                            ),
                          );
                          final refreshed = await api.getGroup(g.id);
                          if (mounted) setState(() => _group = refreshed);
                        },
                      ),
                      _QuickAction(
                        icon: HugeIcons.strokeRoundedSearch01,
                        label: 'Search',
                        color: mutedColor,
                        disabled: true,
                        onTap: null,
                      ),
                      _QuickAction(
                        icon: g.state.isMuted
                            ? HugeIcons.strokeRoundedBellOff
                            : HugeIcons.strokeRoundedBell,
                        label: g.state.isMuted ? 'Unmute' : 'Mute',
                        color: fgColor,
                        onTap: () async {
                          final state = await api.updateUserState(
                            g.id,
                            isMuted: !g.state.isMuted,
                          );
                          if (mounted) {
                            setState(() => _group = g.copyWith(state: state));
                          }
                        },
                      ),
                      _QuickAction(
                        key: _optionsKey,
                        icon: HugeIcons.strokeRoundedEllipsis,
                        label: 'Options',
                        color: fgColor,
                        onTap: () => _openGroupOptionsMenu(g),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),
              ListTile(
                enabled: false,
                leading: Container(
                  width: 24,
                  height: 24,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [AppTheme.primary, AppTheme.cyan],
                    ),
                  ),
                ),
                title: Text(
                  'Customize',
                  style: TextStyle(
                    color: fgColor.withValues(alpha: 0.45),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  'Theme and font',
                  style: TextStyle(color: mutedColor.withValues(alpha: 0.6)),
                ),
              ),
              ListTile(
                leading: HugeIcon(
                  icon: HugeIcons.strokeRoundedLink04,
                  color: fgColor,
                  size: 24,
                ),
                title: Text(
                  'Invite link',
                  style: TextStyle(color: fgColor, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  g.inviteUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: mutedColor),
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GroupInviteLinkScreen(
                      group: g,
                      groupApi: api,
                    ),
                  ),
                ),
              ),
              ListTile(
                leading: HugeIcon(
                  icon: HugeIcons.strokeRoundedUserGroup,
                  color: fgColor,
                  size: 24,
                ),
                title: Text(
                  'People',
                  style: TextStyle(color: fgColor, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  peopleSub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: mutedColor),
                ),
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => GroupPeopleScreen(
                        group: g,
                        myProfileId: myPid,
                        groupApi: api,
                      ),
                    ),
                  );
                  final refreshed = await api.getGroup(g.id);
                  if (mounted) setState(() => _group = refreshed);
                },
              ),
              ListTile(
                leading: HugeIcon(
                  icon: HugeIcons.strokeRoundedLockKeyhole,
                  color: fgColor,
                  size: 24,
                ),
                title: Text(
                  'Privacy & safety',
                  style: TextStyle(color: fgColor, fontWeight: FontWeight.w600),
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GroupPrivacySafetyScreen(
                      group: g,
                      groupApi: api,
                      onReport: () => showReportSheet(
                        context,
                        ref: ref,
                        targetType: ReportTargetType.chat,
                        targetId: g.id,
                        targetLabel: g.name,
                      ),
                    ),
                  ),
                ),
              ),
              ListTile(
                leading: HugeIcon(
                  icon: HugeIcons.strokeRoundedUserEdit01,
                  color: fgColor,
                  size: 24,
                ),
                title: Text(
                  'Nicknames',
                  style: TextStyle(color: fgColor, fontWeight: FontWeight.w600),
                ),
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => GroupNicknamesScreen(
                        group: g,
                        myProfileId: myPid,
                        groupApi: api,
                      ),
                    ),
                  );
                  final refreshed = await api.getGroup(g.id);
                  if (mounted) setState(() => _group = refreshed);
                },
              ),
              ListTile(
                leading: HugeIcon(
                  icon: HugeIcons.strokeRoundedAddTeam,
                  color: fgColor,
                  size: 24,
                ),
                title: Text(
                  'Create a new group chat',
                  style: TextStyle(color: fgColor, fontWeight: FontWeight.w600),
                ),
                onTap: () {
                  final preselected = g.members
                      .where(
                          (m) => m.status == 'active' && m.profileId != myPid)
                      .map(
                        (m) => SuggestedProfile(
                          id: m.profileId,
                          username: m.username,
                          name: m.name,
                          avatarUrl: m.avatarUrl,
                        ),
                      )
                      .toList();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (routeContext) => NewGroupChatScreen(
                        groupApi: api,
                        initialSelected: preselected,
                        onGroupCreated: (group) {
                          Navigator.of(routeContext).pop();
                          if (widget.onGroupCreated != null) {
                            widget.onGroupCreated!(group);
                          } else if (mounted) {
                            context.push('/c/${group.id}', extra: group);
                          }
                        },
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _TabButton(
                      icon: HugeIcons.strokeRoundedImageToVideo,
                      tooltip: 'Shared Media',
                      selected: _activeTab == 0,
                      activeColor: fgColor,
                      inactiveColor: mutedColor,
                      onTap: () => setState(() => _activeTab = 0),
                    ),
                  ),
                  Expanded(
                    child: _TabButton(
                      icon: HugeIcons.strokeRoundedLink04,
                      tooltip: 'Shared Links',
                      selected: _activeTab == 1,
                      activeColor: fgColor,
                      inactiveColor: mutedColor,
                      onTap: () => setState(() => _activeTab = 1),
                    ),
                  ),
                ],
              ),
              Divider(
                  height: 1, color: isDark ? Colors.white12 : Colors.black12),
              Padding(
                padding: const EdgeInsets.all(32),
                child: Center(
                  child: Text(
                    _activeTab == 0
                        ? 'Shared media will appear here'
                        : 'Shared links will appear here',
                    style: TextStyle(color: mutedColor),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isGroup) return _buildGroupBody(context);
    final chatsState = ref.watch(chatsProvider);
    final conv = chatsState.chats
            .where((c) => c.id == widget.chatId)
            .firstOrNull ??
        chatsState.restrictedChats
            .where((c) => c.id == widget.chatId)
            .firstOrNull ??
        chatsState.blockedChats.where((c) => c.id == widget.chatId).firstOrNull;
    final isBlocked =
        conv != null && chatsState.blockedChats.any((c) => c.id == conv.id);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final bgColor = Theme.of(context).scaffoldBackgroundColor;
    final fgColor = cs.onSurface;
    final mutedColor = cs.onSurfaceVariant;

    final mediaMessages = _messages
        .where((m) => m.isMedia && !m.isVoiceMedia && m.mediaRef != null)
        .toList();

    final sharedLinks = <String>[];
    final seenLinks = <String>{};
    for (final m in _messages) {
      if (m.isLocallyDeleted || m.isExpired || m.isUnsent) continue;
      if (m.isMedia || m.isGifOrSticker || m.musicRef != null) continue;
      final linkRef = m.linkRef;
      if (linkRef != null) {
        final normalized = LinkPreviewService.normalizeUrl(linkRef.url);
        if (seenLinks.add(normalized)) {
          sharedLinks.add(normalized);
        }
        continue;
      }
      final text = m.decryptedText;
      if (text == null || text.isEmpty || text.startsWith('FY')) continue;
      for (final raw in LinkPreviewService.extractLinks(text)) {
        final normalized = LinkPreviewService.normalizeUrl(raw);
        if (seenLinks.add(normalized)) {
          sharedLinks.add(normalized);
        }
      }
    }

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: fgColor),
          onPressed: () => context.canPop()
              ? context.pop()
              : context.go('/c/${widget.chatId}'),
        ),
      ),
      body: conv == null
          ? Center(
              child: Text(
                'Chat not found',
                style: TextStyle(color: mutedColor),
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: ListView(
                  children: [
                    const SizedBox(height: 6),
                    Center(
                      child: UserAvatar(
                        username: conv.otherUsername,
                        radius: 44,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Center(
                      child: Text(
                        conv.otherName?.trim().isNotEmpty == true
                            ? conv.otherName!.trim()
                            : conv.otherUsername,
                        style: TextStyle(
                          color: fgColor,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Center(
                      child: Text(
                        '@${conv.otherUsername}',
                        style: TextStyle(
                          color: mutedColor,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 300),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _QuickAction(
                              icon: HugeIcons.strokeRoundedUser,
                              label: 'Profile',
                              color: fgColor,
                              onTap: () =>
                                  context.push('/${conv.otherUsername}'),
                            ),
                            _QuickAction(
                              icon: HugeIcons.strokeRoundedSearch01,
                              label: 'Search',
                              color: mutedColor,
                              disabled: true,
                              onTap: null,
                            ),
                            _QuickAction(
                              icon: conv.isMuted
                                  ? HugeIcons.strokeRoundedBellOff
                                  : HugeIcons.strokeRoundedBell,
                              label: conv.isMuted ? 'Unmute' : 'Mute',
                              color: fgColor,
                              onTap: () => ref
                                  .read(chatsProvider.notifier)
                                  .toggleMute(conv.id),
                            ),
                            _QuickAction(
                              key: _optionsKey,
                              icon: HugeIcons.strokeRoundedEllipsis,
                              label: 'Options',
                              color: fgColor,
                              onTap: () =>
                                  _openOptionsMenu(conv, isBlocked: isBlocked),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    ListTile(
                      enabled: false,
                      leading: Container(
                        width: 24,
                        height: 24,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [AppTheme.primary, AppTheme.cyan],
                          ),
                        ),
                      ),
                      title: Text(
                        'Customize',
                        style: TextStyle(
                          color: fgColor.withValues(alpha: 0.45),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        'Theme and font',
                        style: TextStyle(
                          color: mutedColor.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                    ListTile(
                      leading: HugeIcon(
                        icon: HugeIcons.strokeRoundedClock05,
                        color: fgColor,
                        size: 24,
                      ),
                      title: Text(
                        'Disappearing messages',
                        style: TextStyle(
                          color: fgColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        _timerSubtitle(conv.disappearingTimer),
                        style: TextStyle(color: mutedColor),
                      ),
                      onTap: () => _openDisappearingPicker(conv),
                    ),
                    ListTile(
                      enabled: false,
                      leading: HugeIcon(
                        icon: HugeIcons.strokeRoundedLockKeyhole,
                        color: fgColor.withValues(alpha: 0.45),
                        size: 24,
                      ),
                      title: Text(
                        'Privacy & safety',
                        style: TextStyle(
                          color: fgColor.withValues(alpha: 0.45),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    ListTile(
                      enabled: false,
                      leading: HugeIcon(
                        icon: HugeIcons.strokeRoundedUserEdit01,
                        color: fgColor.withValues(alpha: 0.45),
                        size: 24,
                      ),
                      title: Text(
                        'Nicknames',
                        style: TextStyle(
                          color: fgColor.withValues(alpha: 0.45),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    ListTile(
                      leading: HugeIcon(
                        icon: HugeIcons.strokeRoundedAddTeam,
                        color: fgColor,
                        size: 24,
                      ),
                      title: Text(
                        'Create a group chat',
                        style: TextStyle(
                          color: fgColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onTap: () {
                        final groupApi = GroupApiService(
                          ref.read(secureKeysProvider),
                        );
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (routeContext) => NewGroupChatScreen(
                              groupApi: groupApi,
                              initialSelected: [
                                SuggestedProfile(
                                  id: conv.otherProfileId,
                                  username: conv.otherUsername,
                                  name: conv.otherName,
                                  avatarUrl: AvatarUrlResolver.getCached(
                                    conv.otherUsername,
                                  ),
                                ),
                              ],
                              onGroupCreated: (group) {
                                Navigator.of(routeContext).pop();
                                if (mounted) {
                                  context.push(
                                    '/c/${group.id}',
                                    extra: group,
                                  );
                                }
                              },
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _TabButton(
                            icon: HugeIcons.strokeRoundedImageToVideo,
                            tooltip: 'Shared Media',
                            selected: _activeTab == 0,
                            activeColor: fgColor,
                            inactiveColor: mutedColor,
                            onTap: () => setState(() => _activeTab = 0),
                          ),
                        ),
                        Expanded(
                          child: _TabButton(
                            icon: HugeIcons.strokeRoundedLink04,
                            tooltip: 'Shared Links',
                            selected: _activeTab == 1,
                            activeColor: fgColor,
                            inactiveColor: mutedColor,
                            onTap: () => setState(() => _activeTab = 1),
                          ),
                        ),
                      ],
                    ),
                    Divider(
                      height: 1,
                      color: isDark ? Colors.white12 : Colors.black12,
                    ),
                    if (_loadingMessages)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_activeTab == 0)
                      _buildMediaGrid(mediaMessages, mutedColor)
                    else
                      _buildLinksList(sharedLinks, isDark, fgColor, mutedColor),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildMediaGrid(List<Message> mediaMessages, Color mutedColor) {
    if (mediaMessages.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: Text(
            'No shared media yet',
            style: TextStyle(color: mutedColor),
          ),
        ),
      );
    }
    final myProfileId = ref.read(authProvider).activeProfileId ?? '';
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 2),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 2,
        mainAxisSpacing: 2,
      ),
      itemCount: mediaMessages.length,
      itemBuilder: (context, index) {
        final m = mediaMessages[index];
        return _SharedMediaTile(
          message: m,
          isMine: m.senderId == myProfileId,
        );
      },
    );
  }

  Widget _buildLinksList(
    List<String> links,
    bool isDark,
    Color fgColor,
    Color mutedColor,
  ) {
    if (links.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: Text(
            'No shared links yet',
            style: TextStyle(color: mutedColor),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      child: Column(
        children: links
            .map(
              (url) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _SharedLinkTile(
                  url: url,
                  isDark: isDark,
                  fgColor: fgColor,
                  mutedColor: mutedColor,
                ),
              ),
            )
            .toList(),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.disabled = false,
  });

  final List<List<dynamic>> icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 68,
      child: Opacity(
        opacity: disabled ? 0.45 : 1.0,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: disabled ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                HugeIcon(icon: icon, color: color, size: 24),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.activeColor,
    required this.inactiveColor,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final String tooltip;
  final bool selected;
  final Color activeColor;
  final Color inactiveColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: HugeIcon(
                icon: icon,
                size: 24,
                color: selected ? activeColor : inactiveColor,
              ),
            ),
            Container(
              height: 2,
              color: selected ? activeColor : Colors.transparent,
            ),
          ],
        ),
      ),
    );
  }
}

class _SharedMediaTile extends ConsumerStatefulWidget {
  const _SharedMediaTile({required this.message, required this.isMine});

  final Message message;
  final bool isMine;

  @override
  ConsumerState<_SharedMediaTile> createState() => _SharedMediaTileState();
}

class _SharedMediaTileState extends ConsumerState<_SharedMediaTile> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final mediaRef = widget.message.mediaRef;
    if (mediaRef == null) return;
    final locked = !widget.isMine && mediaRef.policy != ViewPolicy.unlimited;
    final service = ref.read(mediaServiceProvider);
    final cached = await service.cachedBytes(mediaRef);
    if (cached != null && mounted) {
      setState(() => _bytes = cached);
      return;
    }
    if (locked) return;
    try {
      final bytes = await service.fetchAndDecrypt(mediaRef);
      if (mounted) setState(() => _bytes = bytes);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = Theme.of(context).colorScheme.surfaceContainerHigh;
    if (_bytes == null) {
      return Container(
        color: bg,
        child: Center(
          child: HugeIcon(
            icon: HugeIcons.strokeRoundedImageToVideo,
            size: 24,
            color: isDark ? Colors.white24 : Colors.black26,
          ),
        ),
      );
    }
    return GestureDetector(
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MediaViewerScreen(message: widget.message),
          ),
        );
      },
      child: Image.memory(_bytes!, fit: BoxFit.cover),
    );
  }
}

class _SharedLinkTile extends StatefulWidget {
  const _SharedLinkTile({
    required this.url,
    required this.isDark,
    required this.fgColor,
    required this.mutedColor,
  });

  final String url;
  final bool isDark;
  final Color fgColor;
  final Color mutedColor;

  @override
  State<_SharedLinkTile> createState() => _SharedLinkTileState();
}

class _SharedLinkTileState extends State<_SharedLinkTile> {
  LinkMetadata? _meta;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = LinkPreviewService.instance.getCached(widget.url);
    if (cached != null) {
      if (mounted) setState(() => _meta = cached);
      return;
    }
    final fetched = await LinkPreviewService.instance.fetchMetadata(widget.url);
    if (mounted && fetched != null) {
      setState(() => _meta = fetched);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cardColor = cs.surfaceContainer;
    final uri = Uri.tryParse(widget.url);
    final domain = _meta?.domain ??
        uri?.host.replaceFirst(RegExp(r'^www\.'), '') ??
        widget.url;
    final title = (_meta?.title?.isNotEmpty ?? false) ? _meta!.title! : domain;
    final thumbUrl = (_meta?.faviconUrl?.isNotEmpty ?? false)
        ? _meta!.faviconUrl!
        : _meta?.imageUrl;

    return Material(
      color: cardColor,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => confirmAndOpenExternalLink(context, widget.url),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 52,
                  height: 52,
                  color: cs.surfaceContainerHigh,
                  child: thumbUrl != null
                      ? CachedNetworkImageView(
                          url: thumbUrl,
                          width: 52,
                          height: 52,
                          fit: BoxFit.cover,
                          errorWidget: Center(
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedLink04,
                              size: 22,
                              color: widget.mutedColor,
                            ),
                          ),
                        )
                      : Center(
                          child: HugeIcon(
                            icon: HugeIcons.strokeRoundedLink04,
                            size: 22,
                            color: widget.mutedColor,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.fgColor,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      domain,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.mutedColor,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
