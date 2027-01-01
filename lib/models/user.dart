import 'package:flutter/foundation.dart';

@immutable
class User {
  const User({
    required this.id,
    this.email,
    this.emails,
    this.emailVerified = false,
    this.createdAt,
    this.primaryVaultId,
    this.hasKeyVault,
    this.hasPassword,
    this.isServerRecoveryEnabled,
  });

  final String id;
  final String? email;
  final List<Map<String, dynamic>>? emails;
  final bool emailVerified;
  final DateTime? createdAt;
  final String? primaryVaultId;
  final bool? hasKeyVault;
  final bool? hasPassword;
  final bool? isServerRecoveryEnabled;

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

    final rawRecovery =
        json['isServerRecoveryEnabled'] ?? json['serverRecoveryEnabled'];

    return User(
      id: json['id'] as String? ?? 'unknown-user',
      email: json['email'] as String?,
      emails: (json['emails'] as List<dynamic>?)
          ?.whereType<Map<String, dynamic>>()
          .toList(),
      emailVerified: isVerified,
      createdAt: parsedCreatedAt,
      primaryVaultId: json['primary_vault_id'] as String?,
      hasKeyVault: json['hasKeyVault'] is bool ? json['hasKeyVault'] as bool : null,
      hasPassword: json['hasPassword'] is bool ? json['hasPassword'] as bool : null,
      isServerRecoveryEnabled: rawRecovery is bool ? rawRecovery : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (email != null) 'email': email,
        'emails': emails,
        'emailVerified': emailVerified,
        if (createdAt != null) 'created_at': createdAt!.toIso8601String(),
        if (primaryVaultId != null) 'primary_vault_id': primaryVaultId,
        if (hasKeyVault != null) 'hasKeyVault': hasKeyVault,
        if (hasPassword != null) 'hasPassword': hasPassword,
        if (isServerRecoveryEnabled != null)
          'isServerRecoveryEnabled': isServerRecoveryEnabled,
      };

  User copyWith({
    String? id,
    String? email,
    List<Map<String, dynamic>>? emails,
    bool? emailVerified,
    DateTime? createdAt,
    String? primaryVaultId,
    bool? hasKeyVault,
    bool? hasPassword,
    bool? isServerRecoveryEnabled,
  }) {
    return User(
      id: id ?? this.id,
      email: email ?? this.email,
      emails: emails ?? this.emails,
      emailVerified: emailVerified ?? this.emailVerified,
      createdAt: createdAt ?? this.createdAt,
      primaryVaultId: primaryVaultId ?? this.primaryVaultId,
      hasKeyVault: hasKeyVault ?? this.hasKeyVault,
      hasPassword: hasPassword ?? this.hasPassword,
      isServerRecoveryEnabled:
          isServerRecoveryEnabled ?? this.isServerRecoveryEnabled,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is User && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'User(id: $id)';
}
