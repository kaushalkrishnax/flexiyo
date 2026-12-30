import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// Nicknames screen + Edit nickname sheet matching refs `1000027046.jpg` and `1000027049.png`.
class GroupNicknamesScreen extends StatefulWidget {
  const GroupNicknamesScreen({
    super.key,
    required this.group,
    required this.myProfileId,
    required this.groupApi,
  });

  final GroupDetail group;
  final String myProfileId;
  final GroupApiService groupApi;

  @override
  State<GroupNicknamesScreen> createState() => _GroupNicknamesScreenState();
}

class _GroupNicknamesScreenState extends State<GroupNicknamesScreen> {
  late GroupDetail _group = widget.group;

  Future<void> _openPermissionPopup() async {
    final cs = Theme.of(context).colorScheme;
    final selected = await showAppPopup<bool>(
      context: context,
      builder: (ctx) => AppPopup(
        title: 'Who can change your nickname',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('Only you', style: TextStyle(color: cs.onSurface)),
              trailing: HugeIcon(
                icon: !_group.myNicknameEditOpen
                    ? HugeIcons.strokeRoundedCheckmarkCircle02
                    : HugeIcons.strokeRoundedCircle,
                color: !_group.myNicknameEditOpen
                    ? cs.primary
                    : cs.onSurfaceVariant,
                size: 22,
              ),
              onTap: () => Navigator.of(ctx).pop(false),
            ),
            ListTile(
              title: Text(
                'Everyone in this group',
                style: TextStyle(color: cs.onSurface),
              ),
              trailing: HugeIcon(
                icon: _group.myNicknameEditOpen
                    ? HugeIcons.strokeRoundedCheckmarkCircle02
                    : HugeIcons.strokeRoundedCircle,
                color: _group.myNicknameEditOpen
                    ? cs.primary
                    : cs.onSurfaceVariant,
                size: 22,
              ),
              onTap: () => Navigator.of(ctx).pop(true),
            ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    await widget.groupApi.updateNicknamePermission(_group.id, selected);
    setState(() => _group = _group.copyWith(myNicknameEditOpen: selected));
  }

  Future<void> _openEditSheet(GroupMember member) async {
    final ctrl = TextEditingController(text: member.nickname ?? '');
    final saved = await showModalBottomSheet<String?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setSheetState) => Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
            child: Container(
              padding: const EdgeInsets.fromLTRB(
                FlexiyoSpacing.s16,
                FlexiyoSpacing.s12,
                FlexiyoSpacing.s16,
                FlexiyoSpacing.s24,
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Cancel'),
                      ),
                      Text(
                        'Edit nickname',
                        style: TextStyle(
                          fontSize: FlexiyoText.sizeMd,
                          fontWeight: FontWeight.w700,
                          color: cs.onSurface,
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
                        child: const Text(
                          'Done',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: FlexiyoSpacing.s16),
                  UserAvatar(
                    username: member.username,
                    avatarUrl: member.avatarUrl,
                    radius: 38,
                  ),
                  const SizedBox(height: FlexiyoSpacing.s18),
                  TextField(
                    controller: ctrl,
                    maxLength: 32,
                    autofocus: true,
                    onChanged: (_) => setSheetState(() {}),
                    style: TextStyle(color: cs.onSurface),
                    decoration: InputDecoration(
                      labelText: 'Nickname',
                      counterText: '',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(FlexiyoRadius.base),
                      ),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${ctrl.text.length}/32',
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: FlexiyoText.size2xs,
                            ),
                          ),
                          IconButton(
                            onPressed: () {
                              ctrl.clear();
                              setSheetState(() {});
                            },
                            icon: HugeIcon(
                              icon: HugeIcons.strokeRoundedCancelCircle,
                              color: cs.onSurfaceVariant,
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: FlexiyoSpacing.s8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Everyone in the chat will see this nickname.',
                      style: TextStyle(
                        fontSize: FlexiyoText.size2xs,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    ctrl.dispose();
    if (saved == null || !mounted) return;
    await widget.groupApi.updateNickname(
      _group.id,
      member.profileId,
      saved.isEmpty ? null : saved,
    );
    final updated = await widget.groupApi.getGroup(_group.id);
    if (mounted) setState(() => _group = updated);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final members = _group.members.where((m) => m.status == 'active').toList();

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        title: Text(
          'Nicknames',
          style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FlexiyoSpacing.s16,
              vertical: FlexiyoSpacing.s12,
            ),
            child: Column(
              children: [
                Text(
                  'Nicknames are only displayed in this chat.',
                  style: TextStyle(
                    fontSize: FlexiyoText.sizeXs,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: FlexiyoSpacing.s4),
                GestureDetector(
                  onTap: _openPermissionPopup,
                  child: Text(
                    'Change who can edit your nickname',
                    style: TextStyle(
                      fontSize: FlexiyoText.sizeXs,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (final m in members)
            Builder(
              builder: (_) {
                final canEdit = m.profileId == widget.myProfileId ||
                    m.nicknameEditOpen ||
                    _group.myRole == GroupRole.admin;
                return ListTile(
                  leading: UserAvatar(
                    username: m.username,
                    avatarUrl: m.avatarUrl,
                    radius: 23,
                  ),
                  title: Text(
                    m.displayName,
                    style: TextStyle(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    m.role == GroupRole.admin
                        ? 'Admin • ${m.username}'
                        : m.username,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  trailing: canEdit
                      ? HugeIcon(
                          icon: HugeIcons.strokeRoundedArrowRight01,
                          color: cs.onSurfaceVariant,
                          size: 20,
                        )
                      : null,
                  onTap: canEdit ? () => _openEditSheet(m) : null,
                );
              },
            ),
        ],
      ),
    );
  }
}
