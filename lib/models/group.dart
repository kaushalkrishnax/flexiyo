import 'dart:convert';

enum GroupRole { admin, staff, regular, rookie }

extension GroupRoleX on GroupRole {
  String get wire => name;

  String get displayLabel {
    switch (this) {
      case GroupRole.admin:
        return 'Admin';
      case GroupRole.staff:
        return 'Staff';
      case GroupRole.regular:
        return 'Regular';
      case GroupRole.rookie:
        return 'Rookie';
    }
  }

  static GroupRole fromWire(String? raw) {
    switch (raw) {
      case 'admin':
        return GroupRole.admin;
      case 'staff':
        return GroupRole.staff;
      case 'regular':
        return GroupRole.regular;
      default:
        return GroupRole.rookie;
    }
  }
}

class GroupSettings {
  const GroupSettings({
    this.inviteEnabled = true,
    this.whoCanAddMembers = 'all',
    this.whoCanEditInfo = 'admin',
  });

  final bool inviteEnabled;
  final String whoCanAddMembers;
  final String whoCanEditInfo;

  factory GroupSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const GroupSettings();
    return GroupSettings(
      inviteEnabled: json['inviteEnabled'] != false,
      whoCanAddMembers: (json['whoCanAddMembers'] as String?) ?? 'all',
      whoCanEditInfo: (json['whoCanEditInfo'] as String?) ?? 'admin',
    );
  }
}

class GroupUserState {
  const GroupUserState({
    this.unreadCount = 0,
    this.readReceiptsEnabled = true,
    this.typingIndicatorEnabled = true,
    this.isMuted = false,
    this.isRestricted = false,
    this.isBlocked = false,
    this.lastReadAt,
    this.peerSeenAt,
  });

  final int unreadCount;
  final bool readReceiptsEnabled;
  final bool typingIndicatorEnabled;
  final bool isMuted;
  final bool isRestricted;
  final bool isBlocked;
  final int? lastReadAt;
  final int? peerSeenAt;

  GroupUserState copyWith({
    int? unreadCount,
    bool? readReceiptsEnabled,
    bool? typingIndicatorEnabled,
    bool? isMuted,
    bool? isRestricted,
    bool? isBlocked,
  }) =>
      GroupUserState(
        unreadCount: unreadCount ?? this.unreadCount,
        readReceiptsEnabled: readReceiptsEnabled ?? this.readReceiptsEnabled,
        typingIndicatorEnabled:
            typingIndicatorEnabled ?? this.typingIndicatorEnabled,
        isMuted: isMuted ?? this.isMuted,
        isRestricted: isRestricted ?? this.isRestricted,
        isBlocked: isBlocked ?? this.isBlocked,
        lastReadAt: lastReadAt,
        peerSeenAt: peerSeenAt,
      );

  factory GroupUserState.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const GroupUserState();
    return GroupUserState(
      unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
      readReceiptsEnabled: json['readReceiptsEnabled'] != false,
      typingIndicatorEnabled: json['typingIndicatorEnabled'] != false,
      isMuted: json['isMuted'] == true,
      isRestricted: json['isRestricted'] == true,
      isBlocked: json['isBlocked'] == true,
      lastReadAt: (json['lastReadAt'] as num?)?.toInt(),
      peerSeenAt: (json['peerSeenAt'] as num?)?.toInt(),
    );
  }
}

class GroupMember {
  const GroupMember({
    required this.id,
    required this.profileId,
    required this.username,
    this.name,
    this.avatarUrl,
    this.role = GroupRole.rookie,
    this.status = 'active',
    this.nickname,
    this.nicknameEditOpen = true,
    this.isFollowing = false,
    this.joinedAt = 0,
  });

  final String id;
  final String profileId;
  final String username;
  final String? name;
  final String? avatarUrl;
  final GroupRole role;
  final String status;
  final String? nickname;
  final bool nicknameEditOpen;
  final bool isFollowing;
  final int joinedAt;

  String get displayName =>
      (nickname != null && nickname!.trim().isNotEmpty)
          ? nickname!.trim()
          : (name != null && name!.trim().isNotEmpty ? name!.trim() : username);

  String get subtitleWithRole => role == GroupRole.admin
      ? 'Admin • $username'
      : '${role.displayLabel} • $username';

  factory GroupMember.fromJson(Map<String, dynamic> json) => GroupMember(
        id: (json['id'] as String?) ?? '',
        profileId: (json['profileId'] as String?) ?? '',
        username: (json['username'] as String?) ?? '',
        name: json['name'] as String?,
        avatarUrl: json['avatarUrl'] as String?,
        role: GroupRoleX.fromWire(json['role'] as String?),
        status: (json['status'] as String?) ?? 'active',
        nickname: json['nickname'] as String?,
        nicknameEditOpen: json['nicknameEditOpen'] != false,
        isFollowing: json['isFollowing'] == true,
        joinedAt: (json['joinedAt'] as num?)?.toInt() ?? 0,
      );
}

class GroupSummary {
  const GroupSummary({
    required this.id,
    required this.shortId,
    required this.name,
    this.description,
    this.avatarUrl,
    required this.inviteCode,
    required this.inviteUrl,
    this.requireApproval = false,
    this.memberCount = 0,
    this.unreadCount = 0,
    this.isMuted = false,
    this.isRestricted = false,
    this.isBlocked = false,
    this.keyEpoch = 0,
    this.myRole = GroupRole.rookie,
    this.lastMessageAt,
  });

  final String id;
  final String shortId;
  final String name;
  final String? description;
  final String? avatarUrl;
  final String inviteCode;
  final String inviteUrl;
  final bool requireApproval;
  final int memberCount;
  final int unreadCount;
  final bool isMuted;
  final bool isRestricted;
  final bool isBlocked;
  final int keyEpoch;
  final GroupRole myRole;
  final int? lastMessageAt;

  factory GroupSummary.fromJson(Map<String, dynamic> json) => GroupSummary(
        id: (json['id'] as String?) ?? '',
        shortId: (json['shortId'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        description: json['description'] as String?,
        avatarUrl: json['avatarUrl'] as String?,
        inviteCode: (json['inviteCode'] as String?) ?? '',
        inviteUrl: (json['inviteUrl'] as String?) ?? '',
        requireApproval: json['requireApproval'] == true,
        memberCount: (json['memberCount'] as num?)?.toInt() ?? 0,
        unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
        isMuted: json['isMuted'] == true,
        isRestricted: json['isRestricted'] == true,
        isBlocked: json['isBlocked'] == true,
        keyEpoch: (json['keyEpoch'] as num?)?.toInt() ?? 0,
        myRole: GroupRoleX.fromWire(json['myRole'] as String?),
        lastMessageAt: (json['lastMessageAt'] as num?)?.toInt(),
      );
}

class GroupDetail {
  const GroupDetail({
    required this.id,
    required this.shortId,
    required this.ownerProfileId,
    required this.name,
    this.description,
    this.avatarUrl,
    required this.inviteCode,
    required this.inviteUrl,
    this.requireApproval = false,
    this.disappearingTimer = 0,
    this.keyEpoch = 0,
    this.keyRotationRequired = false,
    this.settings = const GroupSettings(),
    this.myRole = GroupRole.rookie,
    this.myNickname,
    this.myNicknameEditOpen = true,
    this.state = const GroupUserState(),
    this.memberCount = 0,
    this.members = const [],
  });

  final String id;
  final String shortId;
  final String ownerProfileId;
  final String name;
  final String? description;
  final String? avatarUrl;
  final String inviteCode;
  final String inviteUrl;
  final bool requireApproval;
  final int disappearingTimer;
  final int keyEpoch;
  final bool keyRotationRequired;
  final GroupSettings settings;
  final GroupRole myRole;
  final String? myNickname;
  final bool myNicknameEditOpen;
  final GroupUserState state;
  final int memberCount;
  final List<GroupMember> members;

  GroupDetail copyWith({
    String? name,
    String? description,
    String? avatarUrl,
    String? inviteCode,
    String? inviteUrl,
    bool? requireApproval,
    GroupSettings? settings,
    bool? myNicknameEditOpen,
    GroupUserState? state,
    List<GroupMember>? members,
    int? memberCount,
  }) =>
      GroupDetail(
        id: id,
        shortId: shortId,
        ownerProfileId: ownerProfileId,
        name: name ?? this.name,
        description: description ?? this.description,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        inviteCode: inviteCode ?? this.inviteCode,
        inviteUrl: inviteUrl ?? this.inviteUrl,
        requireApproval: requireApproval ?? this.requireApproval,
        disappearingTimer: disappearingTimer,
        keyEpoch: keyEpoch,
        keyRotationRequired: keyRotationRequired,
        settings: settings ?? this.settings,
        myRole: myRole,
        myNickname: myNickname,
        myNicknameEditOpen: myNicknameEditOpen ?? this.myNicknameEditOpen,
        state: state ?? this.state,
        memberCount: memberCount ?? this.memberCount,
        members: members ?? this.members,
      );

  factory GroupDetail.fromJson(Map<String, dynamic> json) => GroupDetail(
        id: (json['id'] as String?) ?? '',
        shortId: (json['shortId'] as String?) ?? '',
        ownerProfileId: (json['ownerProfileId'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        description: json['description'] as String?,
        avatarUrl: json['avatarUrl'] as String?,
        inviteCode: (json['inviteCode'] as String?) ?? '',
        inviteUrl: (json['inviteUrl'] as String?) ?? '',
        requireApproval: json['requireApproval'] == true,
        disappearingTimer: (json['disappearingTimer'] as num?)?.toInt() ?? 0,
        keyEpoch: (json['keyEpoch'] as num?)?.toInt() ?? 0,
        keyRotationRequired: json['keyRotationRequired'] == true,
        settings:
            GroupSettings.fromJson(json['settings'] as Map<String, dynamic>?),
        myRole: GroupRoleX.fromWire(json['myRole'] as String?),
        myNickname: json['myNickname'] as String?,
        myNicknameEditOpen: json['myNicknameEditOpen'] != false,
        state: GroupUserState.fromJson(json['state'] as Map<String, dynamic>?),
        memberCount: (json['memberCount'] as num?)?.toInt() ?? 0,
        members: ((json['members'] as List<dynamic>?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(GroupMember.fromJson)
            .toList(),
      );
}

class GroupInviteRef {
  const GroupInviteRef({
    this.v = 1,
    required this.groupId,
    required this.inviteCode,
    required this.name,
    this.avatarUrl,
    this.memberCount = 0,
    this.followedCount = 0,
    this.description,
    this.requireApproval = false,
  });

  static const String prefix = 'FYGROUPINVITE:';

  final int v;
  final String groupId;
  final String inviteCode;
  final String name;
  final String? avatarUrl;
  final int memberCount;
  final int followedCount;
  final String? description;
  final bool requireApproval;

  String toEnvelopeString() => '$prefix${jsonEncode({
        'v': v,
        'groupId': groupId,
        'inviteCode': inviteCode,
        'name': name,
        'avatarUrl': avatarUrl,
        'memberCount': memberCount,
        'followedCount': followedCount,
        'description': description,
      })}';

  static GroupInviteRef? tryParse(String? raw) {
    if (raw == null || !raw.startsWith(prefix)) return null;
    try {
      final map = jsonDecode(raw.substring(prefix.length));
      if (map is! Map<String, dynamic>) return null;
      final groupId = (map['groupId'] as String?) ?? '';
      final inviteCode = (map['inviteCode'] as String?) ?? '';
      final name = (map['name'] as String?) ?? '';
      if (inviteCode.isEmpty || name.isEmpty) return null;
      return GroupInviteRef(
        v: (map['v'] as num?)?.toInt() ?? 1,
        groupId: groupId,
        inviteCode: inviteCode,
        name: name,
        avatarUrl: map['avatarUrl'] as String?,
        memberCount: (map['memberCount'] as num?)?.toInt() ?? 0,
        followedCount: (map['followedCount'] as num?)?.toInt() ?? 0,
        description: map['description'] as String?,
        requireApproval: map['requireApproval'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}

class SuggestedProfile {
  const SuggestedProfile({
    required this.id,
    required this.username,
    this.name,
    this.avatarUrl,
    this.isMutual = false,
  });

  final String id;
  final String username;
  final String? name;
  final String? avatarUrl;
  final bool isMutual;

  String get displayName =>
      (name != null && name!.trim().isNotEmpty) ? name!.trim() : username;

  factory SuggestedProfile.fromJson(Map<String, dynamic> json) =>
      SuggestedProfile(
        id: (json['id'] as String?) ?? '',
        username: (json['username'] as String?) ?? '',
        name: json['name'] as String?,
        avatarUrl: json['avatarUrl'] as String?,
        isMutual: json['isMutual'] == true,
      );
}
