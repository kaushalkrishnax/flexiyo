enum FlickCameraView {
  front,
  rear;

  String get apiValue => name;

  static FlickCameraView fromApi(String? raw) {
    return raw == 'rear' ? FlickCameraView.rear : FlickCameraView.front;
  }
}

enum FlickViewPolicy {
  once,
  twice,
  unlimited;

  String get apiValue => name;

  String get label => switch (this) {
        FlickViewPolicy.once => 'View once',
        FlickViewPolicy.twice => 'View twice',
        FlickViewPolicy.unlimited => 'Unlimited views',
      };

  FlickViewPolicy get next => switch (this) {
        FlickViewPolicy.once => FlickViewPolicy.twice,
        FlickViewPolicy.twice => FlickViewPolicy.unlimited,
        FlickViewPolicy.unlimited => FlickViewPolicy.once,
      };

  static FlickViewPolicy fromApi(String? raw) {
    return switch (raw) {
      'twice' => FlickViewPolicy.twice,
      'unlimited' => FlickViewPolicy.unlimited,
      _ => FlickViewPolicy.once,
    };
  }
}

enum FlickAudienceScope {
  friends,
  closeFriends;

  String get apiValue => this == closeFriends ? 'close_friends' : 'friends';

  String get label => this == closeFriends ? 'Close Friends' : 'Friends';

  static FlickAudienceScope fromApi(String? raw) {
    return raw == 'close_friends'
        ? FlickAudienceScope.closeFriends
        : FlickAudienceScope.friends;
  }
}

class CloseFriendCandidate {
  const CloseFriendCandidate({
    required this.profileId,
    required this.username,
    required this.isCloseFriend,
    this.name,
    this.avatarUrl,
  });

  final String profileId;
  final String username;
  final String? name;
  final String? avatarUrl;
  final bool isCloseFriend;

  String get displayName =>
      (name != null && name!.trim().isNotEmpty) ? name!.trim() : username;

  factory CloseFriendCandidate.fromJson(Map<String, dynamic> json) {
    return CloseFriendCandidate(
      profileId: json['profileId']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      name: json['name']?.toString(),
      avatarUrl: json['avatarUrl']?.toString(),
      isCloseFriend: json['isCloseFriend'] == true,
    );
  }
}

class FlickTopReaction {
  const FlickTopReaction({
    required this.emoji,
    required this.count,
  });

  final String emoji;
  final int count;

  factory FlickTopReaction.fromJson(Map<String, dynamic> json) {
    return FlickTopReaction(
      emoji: json['emoji']?.toString() ?? '',
      count: (json['count'] as num?)?.toInt() ?? 1,
    );
  }
}

class FlickReactionItem {
  const FlickReactionItem({
    required this.profileId,
    required this.username,
    required this.emoji,
    required this.reactedAt,
    this.name,
    this.avatarUrl,
  });

  final String profileId;
  final String username;
  final String? name;
  final String? avatarUrl;
  final String emoji;
  final int reactedAt;

  String get displayName =>
      (name != null && name!.trim().isNotEmpty) ? name!.trim() : username;

  factory FlickReactionItem.fromJson(Map<String, dynamic> json) {
    return FlickReactionItem(
      profileId: json['profileId']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      name: json['name']?.toString(),
      avatarUrl: json['avatarUrl']?.toString(),
      emoji: json['emoji']?.toString() ?? '',
      reactedAt: (json['reactedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class FlickKeyEnvelope {
  const FlickKeyEnvelope({
    required this.epoch,
    required this.recipientUserId,
    required this.vaultId,
    required this.ephemeralPublicKey,
    required this.nonce,
    required this.ciphertext,
    required this.mac,
  });

  final int epoch;
  final String recipientUserId;
  final String vaultId;
  final String ephemeralPublicKey;
  final String nonce;
  final String ciphertext;
  final String mac;

  factory FlickKeyEnvelope.fromJson(Map<String, dynamic> json) {
    return FlickKeyEnvelope(
      epoch: (json['epoch'] as num?)?.toInt() ?? 0,
      recipientUserId: json['recipientUserId']?.toString() ?? '',
      vaultId: json['vaultId']?.toString() ?? '',
      ephemeralPublicKey: json['ephemeralPublicKey']?.toString() ?? '',
      nonce: json['nonce']?.toString() ?? '',
      ciphertext: json['ciphertext']?.toString() ?? '',
      mac: json['mac']?.toString() ?? '',
    );
  }
}

class FlickItem {
  const FlickItem({
    required this.id,
    required this.profileId,
    required this.username,
    required this.cameraView,
    required this.flickUrl,
    required this.createdAt,
    this.scope = FlickAudienceScope.friends,
    this.viewPolicy = FlickViewPolicy.once,
    this.name,
    this.avatarUrl,
    this.viewedTimes,
    this.caption,
    this.encryptionVersion = 1,
    this.keyEpoch = 0,
    this.mediaNonce,
    this.mediaAuthTag,
    this.captionCiphertext,
    this.captionNonce,
    this.captionAuthTag,
    this.keyEnvelope,
    this.topReaction,
    this.reactions = const [],
  });

  final String id;
  final String profileId;
  final String username;
  final String? name;
  final String? avatarUrl;
  final FlickCameraView cameraView;
  final FlickAudienceScope scope;
  final FlickViewPolicy viewPolicy;
  final String flickUrl;
  final String? viewedTimes;
  final int createdAt;
  final String? caption;
  final int encryptionVersion;
  final int keyEpoch;
  final String? mediaNonce;
  final String? mediaAuthTag;
  final String? captionCiphertext;
  final String? captionNonce;
  final String? captionAuthTag;
  final FlickKeyEnvelope? keyEnvelope;
  final FlickTopReaction? topReaction;
  final List<FlickReactionItem> reactions;

  bool get isEncrypted => encryptionVersion == 2;

  String get displayName =>
      (name != null && name!.trim().isNotEmpty) ? name!.trim() : username;

  FlickItem copyWith({
    String? caption,
    bool clearCaption = false,
  }) {
    return FlickItem(
      id: id,
      profileId: profileId,
      username: username,
      scope: scope,
      cameraView: cameraView,
      viewPolicy: viewPolicy,
      flickUrl: flickUrl,
      createdAt: createdAt,
      name: name,
      avatarUrl: avatarUrl,
      viewedTimes: viewedTimes,
      caption: clearCaption ? null : (caption ?? this.caption),
      encryptionVersion: encryptionVersion,
      keyEpoch: keyEpoch,
      mediaNonce: mediaNonce,
      mediaAuthTag: mediaAuthTag,
      captionCiphertext: captionCiphertext,
      captionNonce: captionNonce,
      captionAuthTag: captionAuthTag,
      keyEnvelope: keyEnvelope,
      topReaction: topReaction,
      reactions: reactions,
    );
  }

  factory FlickItem.fromJson(Map<String, dynamic> json) {
    final topRaw = json['topReaction'];
    final reactionsRaw = json['reactions'];
    final envRaw = json['keyEnvelope'];
    return FlickItem(
      id: json['id']?.toString() ?? '',
      profileId: json['profileId']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      name: json['name']?.toString(),
      avatarUrl: json['avatarUrl']?.toString(),
      scope: FlickAudienceScope.fromApi(json['scope']?.toString()),
      cameraView: FlickCameraView.fromApi(json['cameraView']?.toString()),
      viewPolicy: FlickViewPolicy.fromApi(json['viewPolicy']?.toString()),
      flickUrl: json['flickUrl']?.toString() ?? '',
      viewedTimes: json['viewedTimes']?.toString(),
      createdAt: () {
        final raw = (json['createdAt'] as num?)?.toInt() ?? 0;
        return raw > 0 && raw < 100000000000 ? raw * 1000 : raw;
      }(),
      caption: json['caption']?.toString(),
      encryptionVersion: (json['encryptionVersion'] as num?)?.toInt() ?? 1,
      keyEpoch: (json['keyEpoch'] as num?)?.toInt() ?? 0,
      mediaNonce: json['mediaNonce']?.toString(),
      mediaAuthTag: json['mediaAuthTag']?.toString(),
      captionCiphertext: json['captionCiphertext']?.toString(),
      captionNonce: json['captionNonce']?.toString(),
      captionAuthTag: json['captionAuthTag']?.toString(),
      keyEnvelope: envRaw is Map<String, dynamic>
          ? FlickKeyEnvelope.fromJson(envRaw)
          : null,
      topReaction: topRaw is Map<String, dynamic>
          ? FlickTopReaction.fromJson(topRaw)
          : null,
      reactions: reactionsRaw is List
          ? reactionsRaw
              .whereType<Map<String, dynamic>>()
              .map(FlickReactionItem.fromJson)
              .toList()
          : const [],
    );
  }
}
