import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flutter/foundation.dart';

// A one to one chat between the current user and another user.
@immutable
class Chat {
  const Chat({
    required this.id,
    required this.otherProfileId,
    required this.otherUsername,
    this.otherName,
    this.otherAvatarUrl,
    required this.disappearingTimer,
    this.lastMessageAt,
    this.lastMessagePreview,
    this.unreadCount = 0,
    this.requestStatus = 'accepted',
    this.initiatedById,
    this.isPinned = false,
    this.isMuted = false,
    this.isRestricted = false,
    this.isAvailable = true,
    this.peerSeenAt,
    this.lastMessageIsMine = false,
    this.pinnedMessage,
    this.isGroup = false,
    this.memberCount = 0,
    this.activeCallId,
    this.activeCallUuid,
    this.activeCallMode,
    this.activeCallIsGroup = false,
    this.activeCallParticipantCount = 0,
    this.activeCallStartedAt,
    this.createdAt,
  });

  final String id;
  final String otherProfileId;
  final String otherUsername;
  final String? otherName;
  final String? otherAvatarUrl;

  // Timer after a recipient reads a message, after which the message will be deleted. 0 means no timer.
  final int disappearingTimer;
  final DateTime? lastMessageAt;
  final String? lastMessagePreview;
  final int unreadCount;
  final String requestStatus;
  final String? initiatedById;
  final bool isPinned;
  final bool isMuted;
  final bool isRestricted;
  final bool isAvailable;

  // When the other user last read a message of mine; drives "Seen …".
  final DateTime? peerSeenAt;
  final bool lastMessageIsMine;
  final Message? pinnedMessage;
  final bool isGroup;
  final int memberCount;
  final String? activeCallId;
  final String? activeCallUuid;
  final String? activeCallMode;
  final bool activeCallIsGroup;
  final int activeCallParticipantCount;
  final int? activeCallStartedAt;
  final DateTime? createdAt;

  bool get hasActiveCall => activeCallId != null && activeCallId!.isNotEmpty;

  factory Chat.fromJson(Map<String, dynamic> json) {
    final otherUser =
        json['conversant'] is Map ? json['conversant'] as Map : const {};
    final otherProfileId = (json['otherProfileId'] ??
        otherUser['profile_id'] ??
        otherUser['id'] ??
        '') as String;
    final isAvailable = json['isAvailable'] != false &&
        otherUser['is_available'] != false;
    final otherUsername = isAvailable
        ? ((json['otherUsername'] ?? otherUser['username'] ?? 'Unknown')
            as String)
        : 'Unavailable user';
    final otherName =
        isAvailable ? (json['otherName'] ?? otherUser['name']) as String? : null;
    final otherAvatarUrl = isAvailable
        ? (json['otherAvatarUrl'] ?? otherUser['avatar_url']) as String?
        : null;

    final lastMessageAtValue = json['lastMessageAt'];
    DateTime? parsedLastMessageAt;
    if (lastMessageAtValue is int) {
      final ts = lastMessageAtValue > 1e12
          ? lastMessageAtValue
          : lastMessageAtValue * 1000;
      parsedLastMessageAt = DateTime.fromMillisecondsSinceEpoch(ts.toInt());
    }

    final isGroup = json['isGroup'] == true || json['type'] == 'group';
    final groupMap =
        json['group'] is Map ? json['group'] as Map : null;
    final memberCount = (groupMap?['memberCount'] as num?)?.toInt() ??
        (json['memberCount'] as num?)?.toInt() ??
        0;

    return Chat(
      id: json['id'] as String,
      otherProfileId: otherProfileId,
      otherUsername: otherUsername,
      otherName: otherName,
      otherAvatarUrl: otherAvatarUrl,
      disappearingTimer: (json['disappearingTimer'] as int?) ?? 0,
      lastMessageAt: parsedLastMessageAt,
      lastMessagePreview: json['lastMessagePreview'] as String?,
      unreadCount: (json['unreadCount'] as int?) ?? 0,
      requestStatus: json['requestStatus'] as String? ?? 'accepted',
      initiatedById: json['initiatedById'] as String?,
      isPinned: json['isPinned'] == true,
      isMuted: json['isMuted'] == true,
      isRestricted: json['isRestricted'] == true,
      isAvailable: isAvailable,
      peerSeenAt: json['peerSeenAt'] != null
          ? _parseTimestamp(json['peerSeenAt'])
          : null,
      lastMessageIsMine: json['lastMessageIsMine'] == true,
      pinnedMessage: json['pinnedMessage'] is Map<String, dynamic>
          ? Message.fromJson(json['pinnedMessage'] as Map<String, dynamic>)
          : null,
      isGroup: isGroup,
      memberCount: memberCount,
      activeCallId: json['activeCallId'] as String?,
      activeCallUuid: json['activeCallUuid'] as String?,
      activeCallMode: json['activeCallMode'] as String?,
      activeCallIsGroup: json['activeCallIsGroup'] == true,
      activeCallParticipantCount:
          (json['activeCallParticipantCount'] as num?)?.toInt() ?? 0,
      activeCallStartedAt: (json['activeCallStartedAt'] as num?)?.toInt(),
      createdAt: json['createdAt'] != null
          ? _parseTimestamp(json['createdAt'])
          : null,
    );
  }

  static DateTime? _parseTimestamp(dynamic value) {
    if (value is int) {
      final ts = value > 1e12 ? value : value * 1000;
      return DateTime.fromMillisecondsSinceEpoch(ts.toInt());
    }
    if (value is String) return DateTime.tryParse(value);
    return null;
  }

  factory Chat.fromGroupDetail(GroupDetail g) {
    final canonicalId = g.shortId.isNotEmpty ? g.shortId : g.id;
    return Chat(
      id: canonicalId,
      otherProfileId: canonicalId,
      otherUsername: g.name,
      otherName: g.name,
      otherAvatarUrl: g.avatarUrl,
      disappearingTimer: g.disappearingTimer,
      unreadCount: g.state.unreadCount,
      initiatedById: g.ownerProfileId,
      isMuted: g.state.isMuted,
      isRestricted: g.state.isRestricted,
      isAvailable: true,
      isGroup: true,
      memberCount: g.memberCount,
    );
  }

  factory Chat.fromDbJson(Map<String, dynamic> row) {
    final lastMessageAt = row['last_message_at'] as int?;
    return Chat(
      id: row['id'] as String,
      otherProfileId: row['other_profile_id'] as String,
      otherUsername: row['other_username'] as String,
      otherName: row['other_name'] as String?,
      otherAvatarUrl: row['other_avatar_url'] as String?,
      disappearingTimer: (row['disappearing_timer'] as int?) ?? 0,
      lastMessageAt: lastMessageAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastMessageAt),
      lastMessagePreview: row['last_message_preview'] as String?,
      unreadCount: (row['unread_count'] as int?) ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'other_profile_id': otherProfileId,
        'other_username': otherUsername,
        if (otherName != null) 'other_name': otherName,
        if (otherAvatarUrl != null) 'other_avatar_url': otherAvatarUrl,
        'disappearing_timer': disappearingTimer,
        if (lastMessageAt != null)
          'last_message_at': lastMessageAt!.millisecondsSinceEpoch,
        if (lastMessagePreview != null)
          'last_message_preview': lastMessagePreview,
        'unread_count': unreadCount,
        'request_status': requestStatus,
        if (initiatedById != null) 'initiated_by_id': initiatedById,
        'is_pinned': isPinned ? 1 : 0,
        'is_muted': isMuted ? 1 : 0,
        'is_restricted': isRestricted ? 1 : 0,
      };

  Chat copyWith({
    String? id,
    String? otherProfileId,
    String? otherUsername,
    String? otherName,
    String? otherAvatarUrl,
    int? disappearingTimer,
    DateTime? lastMessageAt,
    String? lastMessagePreview,
    int? unreadCount,
    String? requestStatus,
    String? initiatedById,
    bool? isPinned,
    bool? isMuted,
    bool? isRestricted,
    bool? isAvailable,
    bool? isBlocked,
    DateTime? peerSeenAt,
    bool? lastMessageIsMine,
    bool? isGroup,
    int? memberCount,
    Object? activeCallId = _chatFieldUnset,
    Object? activeCallUuid = _chatFieldUnset,
    Object? activeCallMode = _chatFieldUnset,
    bool? activeCallIsGroup,
    int? activeCallParticipantCount,
    Object? activeCallStartedAt = _chatFieldUnset,
    DateTime? createdAt,
  }) {
    return Chat(
      id: id ?? this.id,
      otherProfileId: otherProfileId ?? this.otherProfileId,
      otherUsername: otherUsername ?? this.otherUsername,
      otherName: otherName ?? this.otherName,
      otherAvatarUrl: otherAvatarUrl ?? this.otherAvatarUrl,
      disappearingTimer: disappearingTimer ?? this.disappearingTimer,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      unreadCount: unreadCount ?? this.unreadCount,
      requestStatus: requestStatus ?? this.requestStatus,
      initiatedById: initiatedById ?? this.initiatedById,
      isPinned: isPinned ?? this.isPinned,
      isMuted: isMuted ?? this.isMuted,
      isRestricted: isRestricted ?? this.isRestricted,
      isAvailable: isAvailable ?? this.isAvailable,
      peerSeenAt: peerSeenAt ?? this.peerSeenAt,
      lastMessageIsMine: lastMessageIsMine ?? this.lastMessageIsMine,
      pinnedMessage: pinnedMessage,
      isGroup: isGroup ?? this.isGroup,
      memberCount: memberCount ?? this.memberCount,
      activeCallId: activeCallId == _chatFieldUnset
          ? this.activeCallId
          : activeCallId as String?,
      activeCallUuid: activeCallUuid == _chatFieldUnset
          ? this.activeCallUuid
          : activeCallUuid as String?,
      activeCallMode: activeCallMode == _chatFieldUnset
          ? this.activeCallMode
          : activeCallMode as String?,
      activeCallIsGroup: activeCallIsGroup ?? this.activeCallIsGroup,
      activeCallParticipantCount:
          activeCallParticipantCount ?? this.activeCallParticipantCount,
      activeCallStartedAt: activeCallStartedAt == _chatFieldUnset
          ? this.activeCallStartedAt
          : activeCallStartedAt as int?,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is Chat && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'Chat(id: $id, otherUsername: $otherUsername, otherProfileId: $otherProfileId, isPinned: $isPinned, isMuted: $isMuted, isRestricted: $isRestricted)';
}

const Object _chatFieldUnset = Object();
