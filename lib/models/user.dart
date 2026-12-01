import 'package:flutter/foundation.dart';

/// Represents a user account.
@immutable
class User {
  const User({
    required this.id,
    required this.username,
    this.email,
    this.emailVerified = false,
    this.createdAt,
  });

  final String id;
  final String username;
  final String? email;
  final bool emailVerified;
  final DateTime? createdAt;

  factory User.fromJson(Map<String, dynamic> json) {
    final createdAtValue = json['created_at'] ?? json['createdAt'];
    DateTime? parsedCreatedAt;

    if (createdAtValue is int) {
      final ts = createdAtValue > 1e12 ? createdAtValue : createdAtValue * 1000;
      parsedCreatedAt = DateTime.fromMillisecondsSinceEpoch(ts.toInt());
    } else if (createdAtValue is String) {
      parsedCreatedAt = DateTime.tryParse(createdAtValue);
    }

    final rawVerified = json['emailVerified'] ?? json['email_verified'];
    final isVerified = rawVerified == true || rawVerified == 1;

    return User(
      id: json['id'] as String? ?? 'unknown-user',
      username: json['username'] as String? ?? 'Unknown user',
      email: json['email'] as String?,
      emailVerified: isVerified,
      createdAt: parsedCreatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        if (email != null) 'email': email,
        'emailVerified': emailVerified,
        if (createdAt != null) 'created_at': createdAt!.toIso8601String(),
      };

  User copyWith({
    String? id,
    String? username,
    String? email,
    bool? emailVerified,
    DateTime? createdAt,
  }) {
    return User(
      id: id ?? this.id,
      username: username ?? this.username,
      email: email ?? this.email,
      emailVerified: emailVerified ?? this.emailVerified,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is User && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'User(id: $id, username: $username)';
}
