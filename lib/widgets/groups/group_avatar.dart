import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:material_ui/material_ui.dart';

const List<List<Color>> _kAvatarGradients = [
  [Color(0xFFB892FF), Color(0xFF7B42F6)],
  [Color(0xFFFF99F5), Color(0xFFD904B5)],
  [Color(0xFF93C5FD), Color(0xFF3B82F6)],
  [Color(0xFF67E8F9), Color(0xFF06B6D4)],
  [Color(0xFF86EFAC), Color(0xFF22C55E)],
  [Color(0xFFBEF264), Color(0xFF84CC16)],
  [Color(0xFFFDE047), Color(0xFFFACC15)],
  [Color(0xFFFDBA74), Color(0xFFF97316)],
  [Color(0xFFFCA5A5), Color(0xFFEF4444)],
  [Color(0xFFF9A8D4), Color(0xFFEC4899)],
  [Color(0xFF4C14B8), Color(0xFF8C0B7A)],
  [Color(0xFF1D4ED8), Color(0xFF0E7490)],
];

/// Reusable group avatar:
/// - Renders custom `avatarUrl` (or `emoji:<gradIndex>:<emoji>`) when set.
/// - Otherwise overlaps the top two members' avatars (owner + second member)
///   diagonally with a surface-colored ring.
class GroupAvatar extends StatelessWidget {
  const GroupAvatar({
    super.key,
    required this.groupName,
    this.avatarUrl,
    this.members = const [],
    this.ownerProfileId,
    this.size = 48,
  });

  factory GroupAvatar.fromDetail(
    GroupDetail group, {
    Key? key,
    double size = 48,
  }) =>
      GroupAvatar(
        key: key,
        groupName: group.name,
        avatarUrl: group.avatarUrl,
        members: group.members,
        ownerProfileId: group.ownerProfileId,
        size: size,
      );

  final String groupName;
  final String? avatarUrl;
  final List<GroupMember> members;
  final String? ownerProfileId;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final url = avatarUrl?.trim() ?? '';

    if (url.startsWith('emoji:')) {
      final parts = url.split(':');
      final gradIdx = parts.length >= 3 ? (int.tryParse(parts[1]) ?? 0) : 0;
      final emoji = parts.length >= 3 ? parts.sublist(2).join(':') : '😎';
      final colors = _kAvatarGradients[gradIdx % _kAvatarGradients.length];
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
        ),
        alignment: Alignment.center,
        child: Text(emoji, style: TextStyle(fontSize: size * 0.48)),
      );
    }

    if (url.isNotEmpty) {
      return UserAvatar(
        username: groupName,
        avatarUrl: url,
        radius: size / 2,
      );
    }

    final active = members.where((m) => m.status == 'active').toList();
    if (active.length >= 2) {
      final ordered = <GroupMember>[
        ...active.where((m) => m.profileId == ownerProfileId),
        ...active.where((m) => m.profileId != ownerProfileId),
      ];
      final back = ordered[0];
      final front = ordered[1];
      final subSize = size * 0.68;
      final subRadius = subSize / 2;

      return SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              top: 0,
              child: UserAvatar(
                username: back.username,
                avatarUrl: back.avatarUrl,
                radius: subRadius,
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                padding: EdgeInsets.all(size >= 60 ? 2.5 : 1.5),
                decoration: BoxDecoration(
                  color: cs.surface,
                  shape: BoxShape.circle,
                ),
                child: UserAvatar(
                  username: front.username,
                  avatarUrl: front.avatarUrl,
                  radius: subRadius - (size >= 60 ? 2 : 1),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return UserAvatar(
      username: groupName,
      radius: size / 2,
    );
  }
}
