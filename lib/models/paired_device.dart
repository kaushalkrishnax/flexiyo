import 'package:flutter/foundation.dart';

// An installation registered to the signed in account. Timestamps are Unix seconds, matching the Worker response.
@immutable
class PairedDevice {
  const PairedDevice({
    required this.id,
    required this.installationId,
    required this.status,
    required this.encryptionVersion,
    this.role = 'companion',
    this.deviceName,
    this.platform,
    this.createdAt,
    this.lastSeenAt,
    this.revokedAt,
  });

  final int id;
  final String installationId;
  final String status;
  final int encryptionVersion;
  final String role;
  final String? deviceName;
  final String? platform;
  final int? createdAt;
  final int? lastSeenAt;
  final int? revokedAt;

  bool get isActive => status == 'active';
  bool get isPrimary => role == 'primary';
  bool get supportsChatKeys => encryptionVersion >= 2;
  bool get wasRevoked => revokedAt != null || status == 'revoked';

  String get displayName {
    final name = deviceName?.trim();
    if (name != null && name.isNotEmpty) return name;
    switch (platform?.toLowerCase()) {
      case 'android':
        return 'Android device';
      case 'ios':
        return 'iOS device';
      case 'web':
        return 'Web browser';
      case 'desktop':
        return 'Desktop app';
      default:
        return isPrimary ? 'Primary device' : 'Linked device';
    }
  }

  factory PairedDevice.fromJson(Map<String, dynamic> json) {
    int? seconds(Object? value) => value is num ? value.toInt() : null;
    return PairedDevice(
      id: (json['deviceId'] as num?)?.toInt() ?? 0,
      installationId: json['installationId'] as String? ?? '',
      status: json['status'] as String? ?? 'unknown',
      encryptionVersion: (json['encryptionVersion'] as num?)?.toInt() ?? 2,
      role: json['role'] as String? ?? 'companion',
      deviceName: json['deviceName'] as String?,
      platform: json['platform'] as String?,
      createdAt: seconds(json['createdAt']),
      lastSeenAt: seconds(json['lastSeenAt']),
      revokedAt: seconds(json['revokedAt']),
    );
  }
}
