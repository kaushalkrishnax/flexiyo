import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/storage/secure_keys.dart';

class GroupApiService {
  GroupApiService(this._secureKeys);

  final SecureKeys _secureKeys;

  Future<Dio> _dio() async {
    final token = await _secureKeys.getJwt();
    final profileId = await _secureKeys.getActiveProfileId();
    return Dio(
      BaseOptions(
        baseUrl: AppConstants.apiBaseUrl,
        headers: {
          if (token != null && token.isNotEmpty)
            'Authorization': 'Bearer $token',
          if (profileId != null && profileId.isNotEmpty)
            'X-Profile-Id': profileId,
          'Content-Type': 'application/json',
        },
      ),
    );
  }

  Future<List<SuggestedProfile>> getSuggestedProfiles(
      {String query = ''}) async {
    final dio = await _dio();
    final res =
        await dio.get('/api/groups/suggested', queryParameters: {'q': query});
    final list = (res.data['profiles'] as List<dynamic>?) ?? const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(SuggestedProfile.fromJson)
        .toList();
  }

  Future<List<GroupSummary>> listGroups() async {
    final dio = await _dio();
    final res = await dio.get('/api/groups');
    final list = (res.data['groups'] as List<dynamic>?) ?? const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(GroupSummary.fromJson)
        .toList();
  }

  Future<GroupDetail> createGroup({
    String? name,
    String? description,
    required List<String> memberProfileIds,
    bool requireApproval = false,
  }) async {
    final dio = await _dio();
    final res = await dio.post('/api/groups', data: {
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      if (description != null && description.trim().isNotEmpty)
        'description': description.trim(),
      'memberProfileIds': memberProfileIds,
      'requireApproval': requireApproval,
    });
    return GroupDetail.fromJson(res.data as Map<String, dynamic>);
  }

  Future<GroupDetail> getGroup(String groupId) async {
    final dio = await _dio();
    final res = await dio.get('/api/groups/$groupId');
    return GroupDetail.fromJson(res.data as Map<String, dynamic>);
  }

  Future<GroupDetail> updateGroup(
    String groupId, {
    String? name,
    String? description,
    String? avatarUrl,
    bool? requireApproval,
  }) async {
    final dio = await _dio();
    final res = await dio.patch('/api/groups/$groupId', data: {
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (avatarUrl != null) 'avatarUrl': avatarUrl,
      if (requireApproval != null) 'requireApproval': requireApproval,
    });
    return GroupDetail.fromJson(res.data as Map<String, dynamic>);
  }

  Future<GroupSettings> updateSettings(
    String groupId, {
    bool? inviteEnabled,
    String? whoCanAddMembers,
    String? whoCanEditInfo,
  }) async {
    final dio = await _dio();
    final res = await dio.patch('/api/groups/$groupId/settings', data: {
      if (inviteEnabled != null) 'inviteEnabled': inviteEnabled,
      if (whoCanAddMembers != null) 'whoCanAddMembers': whoCanAddMembers,
      if (whoCanEditInfo != null) 'whoCanEditInfo': whoCanEditInfo,
    });
    return GroupSettings.fromJson(
      (res.data as Map<String, dynamic>)['settings'] as Map<String, dynamic>?,
    );
  }

  Future<({String inviteCode, String inviteUrl})> resetInviteLink(
      String groupId) async {
    final dio = await _dio();
    final res = await dio.post('/api/groups/$groupId/invite/reset');
    final map = res.data as Map<String, dynamic>;
    return (
      inviteCode: (map['inviteCode'] as String?) ?? '',
      inviteUrl: (map['inviteUrl'] as String?) ?? '',
    );
  }

  Future<GroupInviteRef> getInvitePreview(String inviteCode) async {
    final dio = await _dio();
    final res = await dio.get('/api/groups/invite/$inviteCode');
    return GroupInviteRef(
      groupId: (res.data['groupId'] as String?) ?? '',
      inviteCode: (res.data['inviteCode'] as String?) ?? inviteCode,
      name: (res.data['name'] as String?) ?? '',
      avatarUrl: res.data['avatarUrl'] as String?,
      memberCount: (res.data['memberCount'] as num?)?.toInt() ?? 0,
      followedCount: (res.data['followedCount'] as num?)?.toInt() ?? 0,
      description: res.data['description'] as String?,
      requireApproval: res.data['requireApproval'] == true,
    );
  }

  Future<Map<String, dynamic>> joinByInvite(String inviteCode) async {
    final dio = await _dio();
    final res = await dio.post('/api/groups/invite/$inviteCode/join');
    return res.data as Map<String, dynamic>;
  }

  Future<void> addMembers(String groupId, List<String> profileIds) async {
    final dio = await _dio();
    await dio
        .post('/api/groups/$groupId/members', data: {'profileIds': profileIds});
  }

  Future<void> removeOrLeaveMember(String groupId, String profileId,
      {bool ban = false}) async {
    final dio = await _dio();
    await dio.delete(
      '/api/groups/$groupId/members/$profileId',
      queryParameters: ban ? {'ban': 'true'} : null,
    );
  }

  Future<void> updateMemberRole(
      String groupId, String profileId, String role) async {
    final dio = await _dio();
    await dio.patch('/api/groups/$groupId/members/$profileId/role', data: {
      'role': role,
    });
  }

  Future<void> updateNickname(
      String groupId, String profileId, String? nickname) async {
    final dio = await _dio();
    await dio.patch('/api/groups/$groupId/members/$profileId/nickname', data: {
      'nickname': nickname,
    });
  }

  Future<void> updateNicknamePermission(String groupId, bool open) async {
    final dio = await _dio();
    await dio.patch('/api/groups/$groupId/nicknames/permission', data: {
      'nicknameEditOpen': open,
    });
  }

  Future<GroupUserState> updateUserState(
    String groupId, {
    bool? readReceiptsEnabled,
    bool? typingIndicatorEnabled,
    bool? isMuted,
    bool? isRestricted,
    bool? isBlocked,
  }) async {
    final dio = await _dio();
    final res = await dio.patch('/api/groups/$groupId/state', data: {
      if (readReceiptsEnabled != null)
        'readReceiptsEnabled': readReceiptsEnabled,
      if (typingIndicatorEnabled != null)
        'typingIndicatorEnabled': typingIndicatorEnabled,
      if (isMuted != null) 'isMuted': isMuted,
      if (isRestricted != null) 'isRestricted': isRestricted,
      if (isBlocked != null) 'isBlocked': isBlocked,
    });
    return GroupUserState.fromJson(res.data as Map<String, dynamic>);
  }

  Future<Dio> _deviceDio(String installationId) async {
    final dio = await _dio();
    dio.options.headers['X-Installation-Id'] = installationId;
    return dio;
  }

  Future<List<Map<String, dynamic>>> getDeviceKeys(String groupId) async {
    final dio = await _dio();
    final res = await dio.get('/api/groups/$groupId/keys/devices');
    return ((res.data['devices'] as List<dynamic>?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  Future<Map<String, dynamic>> getKeyEpochs(String groupId) async {
    final dio = await _dio();
    final res = await dio.get('/api/groups/$groupId/keys/epochs');
    return res.data as Map<String, dynamic>;
  }

  Future<void> publishEpoch({
    required String groupId,
    required String installationId,
    required int epoch,
    required List<Map<String, dynamic>> envelopes,
  }) async {
    final dio = await _deviceDio(installationId);
    await dio.post('/api/groups/$groupId/keys/epochs', data: {
      'epoch': epoch,
      'envelopes': envelopes,
    });
  }

  Future<List<Map<String, dynamic>>> getEnvelopes({
    required String groupId,
    required String installationId,
    int? epoch,
  }) async {
    final dio = await _deviceDio(installationId);
    final res = await dio.get(
      '/api/groups/$groupId/keys/envelopes',
      queryParameters: epoch == null ? null : {'epoch': epoch},
    );
    return ((res.data['envelopes'] as List<dynamic>?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  String? lastMessagesHiddenReason;

  Future<List<Map<String, dynamic>>> listMessages(
    String groupId, {
    int limit = 50,
    String? before,
  }) async {
    final dio = await _dio();
    final res = await dio.get(
      '/api/groups/$groupId/messages',
      queryParameters: {
        'limit': limit,
        if (before != null) 'before': before,
      },
    );
    if (res.data is Map) {
      lastMessagesHiddenReason = (res.data as Map)['hiddenReason'] as String?;
    } else {
      lastMessagesHiddenReason = null;
    }
    return ((res.data['messages'] as List<dynamic>?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  Future<Map<String, dynamic>> sendMessage({
    required String groupId,
    required String installationId,
    required Map<String, dynamic> payload,
  }) async {
    final dio = await _deviceDio(installationId);
    final res = await dio.post('/api/groups/$groupId/messages', data: payload);
    return res.data as Map<String, dynamic>;
  }

  Future<GroupDetail> uploadGroupAvatar(
    String groupId,
    Uint8List imageBytes,
  ) async {
    final dio = await _dio();
    final res = await dio.post(
      '/api/groups/$groupId/avatar',
      data: Stream.fromIterable([imageBytes]),
      options: Options(
        headers: {
          'Content-Type': 'image/webp',
          'Content-Length': imageBytes.length.toString(),
        },
      ),
    );
    return GroupDetail.fromJson(res.data as Map<String, dynamic>);
  }

  Future<void> markRead(String groupId) async {
    final dio = await _dio();
    await dio.post('/api/groups/$groupId/read');
  }
}
