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

class FlickItem {
  const FlickItem({
    required this.id,
    required this.profileId,
    required this.username,
    required this.cameraView,
    required this.viewPolicy,
    required this.flickUrl,
    required this.createdAt,
    this.avatarUrl,
    this.viewedTimes,
    this.caption,
  });

  final String id;
  final String profileId;
  final String username;
  final String? avatarUrl;
  final FlickCameraView cameraView;
  final FlickViewPolicy viewPolicy;
  final String flickUrl;
  final String? viewedTimes;
  final int createdAt;
  final String? caption;

  factory FlickItem.fromJson(Map<String, dynamic> json) {
    return FlickItem(
      id: json['id']?.toString() ?? '',
      profileId: json['profileId']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      avatarUrl: json['avatarUrl']?.toString(),
      cameraView: FlickCameraView.fromApi(json['cameraView']?.toString()),
      viewPolicy: FlickViewPolicy.fromApi(json['viewPolicy']?.toString()),
      flickUrl: json['flickUrl']?.toString() ?? '',
      viewedTimes: json['viewedTimes']?.toString(),
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      caption: json['caption']?.toString(),
    );
  }
}
