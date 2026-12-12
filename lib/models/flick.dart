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
  twice;

  String get apiValue => name;

  static FlickViewPolicy fromApi(String? raw) {
    return raw == 'twice' ? FlickViewPolicy.twice : FlickViewPolicy.once;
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

class FlickItem {
  const FlickItem({
    required this.id,
    required this.profileId,
    required this.username,
    required this.cameraView,
    required this.flickUrl,
    required this.createdAt,
    this.viewPolicy = FlickViewPolicy.once,
    this.name,
    this.avatarUrl,
    this.viewedTimes,
    this.caption,
    this.topReaction,
    this.reactions = const [],
  });

  final String id;
  final String profileId;
  final String username;
  final String? name;
  final String? avatarUrl;
  final FlickCameraView cameraView;
  final FlickViewPolicy viewPolicy;
  final String flickUrl;
  final String? viewedTimes;
  final int createdAt;
  final String? caption;
  final FlickTopReaction? topReaction;
  final List<FlickReactionItem> reactions;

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
      cameraView: cameraView,
      viewPolicy: viewPolicy,
      flickUrl: flickUrl,
      createdAt: createdAt,
      name: name,
      avatarUrl: avatarUrl,
      viewedTimes: viewedTimes,
      caption: clearCaption ? null : (caption ?? this.caption),
      topReaction: topReaction,
      reactions: reactions,
    );
  }

  factory FlickItem.fromJson(Map<String, dynamic> json) {
    final topRaw = json['topReaction'];
    final reactionsRaw = json['reactions'];
    return FlickItem(
      id: json['id']?.toString() ?? '',
      profileId: json['profileId']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      name: json['name']?.toString(),
      avatarUrl: json['avatarUrl']?.toString(),
      cameraView: FlickCameraView.fromApi(json['cameraView']?.toString()),
      viewPolicy: FlickViewPolicy.fromApi(json['viewPolicy']?.toString()),
      flickUrl: json['flickUrl']?.toString() ?? '',
      viewedTimes: json['viewedTimes']?.toString(),
      createdAt: () {
        final raw = (json['createdAt'] as num?)?.toInt() ?? 0;
        return raw > 0 && raw < 100000000000 ? raw * 1000 : raw;
      }(),
      caption: json['caption']?.toString(),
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
