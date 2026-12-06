import 'package:flexiyo/models/user_profile.dart';
import 'package:flutter/foundation.dart';

@immutable
class PendingRequest {
  const PendingRequest({
    required this.id,
    required this.senderId,
    required this.receiverId,
    required this.type,
    this.content,
    this.isApproved = false,
    required this.createdAt,
    required this.sender,
  });

  final String id;
  final String senderId;
  final String receiverId;
  final String type;
  final String? content;
  final bool isApproved;
  final DateTime createdAt;
  final UserProfile sender;

  factory PendingRequest.fromJson(Map<String, dynamic> json) {
    final createdRaw = (json['createdAt'] as num?)?.toInt() ?? 0;
    final createdMs = createdRaw > 1e12 ? createdRaw : createdRaw * 1000;
    final senderMap = (json['sender'] as Map<String, dynamic>?) ?? const {};
    return PendingRequest(
      id: json['id'] as String? ?? '',
      senderId: json['senderId'] as String? ?? '',
      receiverId: json['receiverId'] as String? ?? '',
      type: json['type'] as String? ?? 'follow',
      content: json['content'] as String?,
      isApproved: json['isApproved'] == true || json['isApproved'] == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdMs),
      sender: UserProfile(
        id: (senderMap['profile_id'] ?? senderMap['id'] ?? '') as String,
        username: (senderMap['username'] ?? '') as String,
        name: senderMap['name'] as String?,
        avatarUrl: senderMap['avatar_url'] as String?,
      ),
    );
  }
}
