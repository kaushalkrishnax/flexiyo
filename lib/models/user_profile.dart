import 'dart:convert';

import 'package:flutter/foundation.dart';

@immutable
class BioLink {
  const BioLink({required this.label, required this.url});

  final String label;
  final String url;

  factory BioLink.fromJson(Map<String, dynamic> json) {
    return BioLink(
      label: json['label'] as String? ?? '',
      url: json['url'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'label': label,
        'url': url,
      };
}

@immutable
class UserProfile {
  const UserProfile({
    required this.id,
    this.userId,
    required this.username,
    this.name,
    this.pronouns,
    this.bioWork,
    this.bioText,
    this.bioLinks,
    this.avatarUrl,
    this.bannerUrl,
    this.postsCount = 0,
    this.followersCount = 0,
    this.followingCount = 0,
    this.matesCount = 0,
    this.isFollowing = false,
    this.isFollowedBy = false,
    this.isRequested = false,
    this.basedIn,
    this.profileNumber = 1,
    this.profileType = 'user',
    this.isPrivate = false,
    this.isAvailable = true,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String? userId;
  final String username;
  final String? name;
  final List<String>? pronouns;
  final String? bioWork;
  final String? bioText;
  final List<BioLink>? bioLinks;
  final String? avatarUrl;
  final String? bannerUrl;
  final int postsCount;
  final int followersCount;
  final int followingCount;
  final int matesCount;
  final bool isFollowing;
  final bool isFollowedBy;
  final bool isRequested;
  final String? basedIn;
  final int profileNumber;
  final String profileType;
  final bool isPrivate;
  final bool isAvailable;
  final int? createdAt;
  final int? updatedAt;

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    List<String>? parsedPronouns;
    final rawPronouns = json['pronouns'];
    if (rawPronouns is List) {
      parsedPronouns = rawPronouns.map((e) => e.toString()).toList();
    } else if (rawPronouns is String && rawPronouns.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPronouns);
        if (decoded is List) {
          parsedPronouns = decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {}
    }

    List<BioLink>? parsedLinks;
    final rawLinks = json['bio_links'];
    if (rawLinks is List) {
      parsedLinks = rawLinks
          .whereType<Map<String, dynamic>>()
          .map(BioLink.fromJson)
          .toList();
    } else if (rawLinks is String && rawLinks.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawLinks);
        if (decoded is List) {
          parsedLinks = decoded
              .whereType<Map<String, dynamic>>()
              .map(BioLink.fromJson)
              .toList();
        }
      } catch (_) {}
    }

    final rawIsFollowing = json['is_following'];
    final isFollowing = rawIsFollowing == true || rawIsFollowing == 1;
    final rawIsFollowedBy = json['is_followed_by'];
    final isFollowedBy = rawIsFollowedBy == true || rawIsFollowedBy == 1;
    final rawIsRequested = json['is_requested'];
    final isRequested = rawIsRequested == true || rawIsRequested == 1;
    final rawIsPrivate = json['is_private'];
    final isPrivate = rawIsPrivate == true || rawIsPrivate == 1;
    final rawIsAvailable = json['is_available'];
    final isAvailable = rawIsAvailable != false && rawIsAvailable != 0;
    final rawProfileType = json['profile_type'] as String?;
    final profileType =
        (rawProfileType == 'creator' || rawProfileType == 'business')
            ? rawProfileType!
            : 'user';

    return UserProfile(
      id: json['id'] as String? ?? '',
      userId: json['user_id'] as String?,
      username: json['username'] as String? ?? '',
      name: json['name'] as String?,
      pronouns: parsedPronouns,
      bioWork: json['bio_work'] as String?,
      bioText: json['bio_text'] as String?,
      bioLinks: parsedLinks,
      avatarUrl: json['avatar_url'] as String?,
      bannerUrl: json['banner_url'] as String?,
      postsCount: (json['posts_count'] as num?)?.toInt() ?? 0,
      followersCount: (json['followers_count'] as num?)?.toInt() ?? 0,
      followingCount: (json['following_count'] as num?)?.toInt() ?? 0,
      matesCount: (json['mates_count'] as num?)?.toInt() ?? 0,
      isFollowing: isFollowing,
      isFollowedBy: isFollowedBy,
      isRequested: isRequested,
      basedIn: json['based_in'] as String?,
      profileNumber: (json['profile_number'] as num?)?.toInt() ?? 1,
      profileType: profileType,
      isPrivate: isPrivate,
      isAvailable: isAvailable,
      createdAt: (json['created_at'] as num?)?.toInt(),
      updatedAt: (json['updated_at'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toDbRow() => {
        'id': id,
        'user_id': userId,
        'username': username,
        'name': name,
        'pronouns': pronouns != null ? jsonEncode(pronouns) : null,
        'bio_work': bioWork,
        'bio_text': bioText,
        'bio_links': bioLinks != null
            ? jsonEncode(bioLinks!.map((l) => l.toJson()).toList())
            : null,
        'avatar_url': avatarUrl,
        'banner_url': bannerUrl,
        'posts_count': postsCount,
        'followers_count': followersCount,
        'following_count': followingCount,
        'mates_count': matesCount,
        'is_following': isFollowing ? 1 : 0,
        'is_followed_by': isFollowedBy ? 1 : 0,
        'based_in': basedIn,
        'profile_number': profileNumber,
        'profile_type': profileType,
        'is_private': isPrivate ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  UserProfile copyWith({
    String? id,
    String? userId,
    String? username,
    String? name,
    List<String>? pronouns,
    String? bioWork,
    String? bioText,
    List<BioLink>? bioLinks,
    String? avatarUrl,
    String? bannerUrl,
    int? postsCount,
    int? followersCount,
    int? followingCount,
    int? matesCount,
    bool? isFollowing,
    bool? isFollowedBy,
    bool? isRequested,
    String? basedIn,
    int? profileNumber,
    String? profileType,
    bool? isPrivate,
    bool? isAvailable,
    int? createdAt,
    int? updatedAt,
  }) {
    return UserProfile(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      username: username ?? this.username,
      name: name ?? this.name,
      pronouns: pronouns ?? this.pronouns,
      bioWork: bioWork ?? this.bioWork,
      bioText: bioText ?? this.bioText,
      bioLinks: bioLinks ?? this.bioLinks,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      bannerUrl: bannerUrl ?? this.bannerUrl,
      postsCount: postsCount ?? this.postsCount,
      followersCount: followersCount ?? this.followersCount,
      followingCount: followingCount ?? this.followingCount,
      matesCount: matesCount ?? this.matesCount,
      isFollowing: isFollowing ?? this.isFollowing,
      isFollowedBy: isFollowedBy ?? this.isFollowedBy,
      isRequested: isRequested ?? this.isRequested,
      basedIn: basedIn ?? this.basedIn,
      profileNumber: profileNumber ?? this.profileNumber,
      profileType: profileType ?? this.profileType,
      isPrivate: isPrivate ?? this.isPrivate,
      isAvailable: isAvailable ?? this.isAvailable,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

@immutable
class FollowListPage {
  const FollowListPage({required this.profiles, this.nextCursor});

  final List<UserProfile> profiles;
  final String? nextCursor;
}
