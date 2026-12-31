import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/models/flick.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/models/note.dart';
import 'package:flexiyo/models/pending_request.dart';
import 'package:flexiyo/models/user.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/device_fingerprint_service.dart';
import 'package:flexiyo/services/suggested_profiles_cache.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ProfilePagePayload {
  const ProfilePagePayload({
    required this.profile,
    required this.canViewFollowLists,
    required this.initialFollowers,
    required this.initialFollowing,
    required this.suggestedProfiles,
  });

  final UserProfile profile;
  final bool canViewFollowLists;
  final List<UserProfile> initialFollowers;
  final List<UserProfile> initialFollowing;
  final List<SuggestedProfile> suggestedProfiles;
}

// Dio HTTP client for the Flexiyo backend; attaches the JWT to every request.
class ApiService {
  ApiService(this._secureKeys, {this.onServerRejected}) {
    _dio = Dio(
      BaseOptions(
        baseUrl: AppConstants.apiBaseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        headers: {'Content-Type': 'application/json'},
      ),
    );

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final token = await _secureKeys.getJwt();
          if (token != null) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          final activeProfileId = await _secureKeys.getActiveProfileId();
          if (activeProfileId != null && activeProfileId.isNotEmpty) {
            options.headers['X-Profile-Id'] = activeProfileId;
          }
          final installationId =
              await _secureKeys.readString('flexiyo.installation_id');
          if (installationId != null && installationId.isNotEmpty) {
            options.headers['X-Installation-Id'] = installationId;
          }
          final deviceHash =
              await DeviceFingerprintService.getDeviceRateLimitHash();
          options.headers['X-Device-Rate-Limit-Hash'] = deviceHash;
          handler.next(options);
        },
        onError: (error, handler) {
          final status = error.response?.statusCode;
          final path = error.requestOptions.path;
          final isAuthAttempt = path.contains('/auth/login') ||
              path.contains('/auth/register') ||
              path.contains('/auth/google') ||
              path.contains('/verify-password') ||
              path.contains('/account/password') ||
              path.contains('/devices/v2/register');
          if (status == 401 && !isAuthAttempt) {
            if (onServerRejected != null) {
              unawaited(onServerRejected!());
            }
          }
          handler.next(error);
        },
      ),
    );
  }

  late final Dio _dio;
  final SecureKeys _secureKeys;
  final Future<void> Function()? onServerRejected;

  Future<Map<String, dynamic>> login({
    required String username,
    required String password,
    String? sessionDeviceHash,
  }) async {
    return _post('/api/auth/login', {
      'username': username,
      'password': password,
      if (sessionDeviceHash != null) 'sessionDeviceHash': sessionDeviceHash,
    });
  }

  Future<Map<String, dynamic>> register({
    required String username,
    required String password,
    String? email,
    String? sessionDeviceHash,
  }) async {
    return _post('/api/auth/register', {
      'username': username,
      'password': password,
      if (email != null && email.isNotEmpty) 'email': email,
      if (sessionDeviceHash != null) 'sessionDeviceHash': sessionDeviceHash,
    });
  }

  Future<Map<String, dynamic>> checkUsernameAvailability(
      String username) async {
    final data = await _get(
      '/api/auth/check-username',
      params: {'username': username},
    );
    return data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> loginWithGoogle({
    required String idToken,
    String? sessionDeviceHash,
  }) async {
    return _post('/api/auth/google', {
      'idToken': idToken,
      if (sessionDeviceHash != null) 'sessionDeviceHash': sessionDeviceHash,
    });
  }

  Future<Map<String, dynamic>> addOrUpdateEmail(String email) async {
    return _post('/api/auth/email', {'email': email});
  }

  Future<Map<String, dynamic>> verifyEmail(String code) async {
    return _post('/api/auth/email/verify', {'code': code});
  }

  // Registers this device's FCM token so background notifications reach it.
  Future<void> registerPushToken(String token,
      {required String platform}) async {
    await _post('/api/push/register', {'token': token, 'platform': platform});
  }

  // Removes this device's token on sign out.
  Future<void> unregisterPushToken(String token) async {
    await _post('/api/push/unregister', {'token': token});
  }

  Future<String?> getVapidPublicKey() async {
    final data =
        await _get('/api/push/vapid-public-key') as Map<String, dynamic>;
    final key = data['publicKey'];
    return key is String && key.isNotEmpty ? key : null;
  }

  // Reuses the in-app update check so the web download dialog offers the newest
  // published release (betas included) instead of GitHub's stable-only latest.
  Future<Map<String, dynamic>> getLatestRelease() => checkForUpdate(
        version: '0.0.0',
        arch: 'arm64-v8a',
        platform: 'android',
      );

  Future<Map<String, dynamic>> registerChatKeyDevice({
    required String installationId,
    required String identityPublicKey,
    String? sessionDeviceHash,
  }) =>
      _post('/api/devices/v2/register', {
        'installationId': installationId,
        'identityPublicKey': identityPublicKey,
        if (sessionDeviceHash != null) 'sessionDeviceHash': sessionDeviceHash,
      });

  Future<List<Map<String, dynamic>>> fetchChatDeviceKeys(
    String userId,
  ) async {
    final data = await _get('/api/devices/identity-keys/$userId')
        as Map<String, dynamic>;
    return ((data['devices'] as List<dynamic>?) ?? const [])
        .cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> fetchChatKeyEpochs(
    String chatId,
  ) async =>
      await _get('/api/chats/$chatId/key-epochs') as Map<String, dynamic>;

  Future<Map<String, dynamic>> publishChatKeyEpoch({
    required String chatId,
    required int epoch,
    required List<Map<String, dynamic>> envelopes,
  }) =>
      _post('/api/chats/$chatId/key-epochs', {
        'epoch': epoch,
        'envelopes': envelopes,
      });

  Future<Map<String, dynamic>> addChatKeyEnvelopes({
    required String chatId,
    required int epoch,
    required List<Map<String, dynamic>> envelopes,
  }) =>
      _post('/api/chats/$chatId/key-envelopes', {
        'epoch': epoch,
        'envelopes': envelopes,
      });

  Future<Map<String, dynamic>> fetchChatKeyEnvelopes(
    String chatId, {
    int? epoch,
  }) async =>
      await _get(
        '/api/chats/$chatId/key-envelopes',
        params: epoch == null ? null : {'epoch': epoch},
      ) as Map<String, dynamic>;

  Future<Map<String, dynamic>> fetchChatKeyEnvelopesBatch(
    List<({String chatId, int? epoch})> items,
  ) =>
      _post('/api/chats/key-envelopes/batch', {
        'items': items
            .map((item) => {
                  'chatId': item.chatId,
                  if (item.epoch != null) 'epoch': item.epoch,
                })
            .toList(),
      });

  Future<
      ({
        List<Map<String, dynamic>> items,
        bool hasMore,
        int unreadCount,
      })> getNotifications({
    int limit = 20,
    int offset = 0,
  }) async {
    final data = await _get('/api/notifications', params: {
      'limit': limit,
      'offset': offset,
    }) as Map<String, dynamic>;
    final raw = (data['items'] as List<dynamic>?) ?? const [];
    return (
      items: raw.whereType<Map<String, dynamic>>().toList(),
      hasMore: data['hasMore'] == true,
      unreadCount: (data['unreadCount'] as num?)?.toInt() ?? 0,
    );
  }

  Future<void> markNotificationsRead() async {
    await _post('/api/notifications/read', const {});
  }

  Future<Map<String, dynamic>> initDevicePairingToken(
    String encryptedKeyBundle,
  ) =>
      _post('/api/devices/pairing/init', {
        'encryptedKeyBundle': encryptedKeyBundle,
      });

  Future<Map<String, dynamic>> claimDevicePairingToken({
    String? pairingId,
    String? manualCode,
    required String installationId,
    required String identityPublicKey,
    required String sessionDeviceHash,
  }) =>
      _post('/api/devices/pairing/claim', {
        if (pairingId != null && pairingId.isNotEmpty) 'pairingId': pairingId,
        if (manualCode != null && manualCode.isNotEmpty)
          'manualCode': manualCode,
        'installationId': installationId,
        'identityPublicKey': identityPublicKey,
        'sessionDeviceHash': sessionDeviceHash,
      });

  Future<Map<String, dynamic>> createPairingSession(
    String initiatorEphemeralPublic,
  ) =>
      _post('/api/devices/pairing/create', {
        'initiatorEphemeralPublic': initiatorEphemeralPublic,
      });

  Future<Map<String, dynamic>> joinPairingSession({
    required String sessionId,
    required String installationId,
    required String identityPublicKey,
    required String joinedEphemeralPublic,
    required String nonce,
    required String ciphertext,
    required String mac,
  }) =>
      _post('/api/devices/pairing/$sessionId/join', {
        'installationId': installationId,
        'identityPublicKey': identityPublicKey,
        'joinedEphemeralPublic': joinedEphemeralPublic,
        'nonce': nonce,
        'ciphertext': ciphertext,
        'mac': mac,
      });

  Future<Map<String, dynamic>> getPairingSession(String sessionId) async =>
      await _get('/api/devices/pairing/$sessionId') as Map<String, dynamic>;

  Future<Map<String, dynamic>> approvePairingSession(String sessionId) =>
      _post('/api/devices/pairing/$sessionId/approve', const {});

  Future<void> cancelPairingSession(String sessionId) async {
    await _post('/api/devices/pairing/$sessionId/cancel', const {});
  }

  Future<List<Map<String, dynamic>>> fetchDevices() async {
    final data = await _get('/api/devices') as Map<String, dynamic>;
    return ((data['devices'] as List<dynamic>?) ?? const [])
        .cast<Map<String, dynamic>>();
  }

  Future<void> revokeDevice(int deviceId, {bool revokeAll = false}) async {
    if (revokeAll) {
      await _dio.delete<dynamic>(
        '/api/devices/$deviceId',
        data: {'revokeAll': true},
      );
      return;
    }
    await _delete('/api/devices/$deviceId');
  }

  Future<Map<String, dynamic>> transferPrimaryDevice(int deviceId) =>
      _post('/api/devices/$deviceId/transfer-primary', const {});

  Future<Map<String, dynamic>> initCompanionPairing({
    required String installationId,
    required String identityPublicKey,
    required String ephemeralPublicKey,
    String? deviceName,
    String? platform,
  }) =>
      _post('/api/devices/pairing/companion/init', {
        'installationId': installationId,
        'identityPublicKey': identityPublicKey,
        'ephemeralPublicKey': ephemeralPublicKey,
        if (deviceName != null && deviceName.isNotEmpty)
          'deviceName': deviceName,
        if (platform != null && platform.isNotEmpty) 'platform': platform,
      });

  Future<Map<String, dynamic>> previewCompanionPairing({
    String? sessionId,
    String? manualCode,
  }) async {
    final query = <String, dynamic>{
      if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
      if (manualCode != null && manualCode.isNotEmpty) 'manualCode': manualCode,
    };
    final resp = await _dio.get<dynamic>(
      '/api/devices/pairing/companion/preview',
      queryParameters: query,
    );
    return resp.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> approveCompanionPairing({
    required String sessionId,
    required String approverEphemeralPublic,
    required String encryptedSessionNonce,
    required String encryptedSessionCiphertext,
    required String encryptedSessionMac,
    String? companionIdentityPublicKey,
  }) =>
      _post('/api/devices/pairing/companion/$sessionId/approve', {
        'approverEphemeralPublic': approverEphemeralPublic,
        'encryptedSessionNonce': encryptedSessionNonce,
        'encryptedSessionCiphertext': encryptedSessionCiphertext,
        'encryptedSessionMac': encryptedSessionMac,
        if (companionIdentityPublicKey != null)
          'companionIdentityPublicKey': companionIdentityPublicKey,
      });

  Future<Map<String, dynamic>> getCompanionPairingStatus(
      String sessionId) async {
    final data = await _get('/api/devices/pairing/companion/$sessionId/status');
    return data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> claimCompanionPairing(String sessionId) =>
      _post('/api/devices/pairing/companion/$sessionId/claim', const {});

  Future<void> uploadCompanionHistory(
    String sessionId,
    List<int> encryptedBytes,
  ) async {
    await _dio.put<dynamic>(
      '/api/devices/pairing/companion/$sessionId/history',
      data: encryptedBytes,
      options: Options(contentType: 'application/octet-stream'),
    );
  }

  Future<List<int>> downloadCompanionHistory(String sessionId) async {
    final resp = await _dio.get<List<int>>(
      '/api/devices/pairing/companion/$sessionId/history',
      options: Options(responseType: ResponseType.bytes),
    );
    return resp.data ?? const [];
  }

  Future<void> logout() => _post('/api/auth/logout', const {});

  Future<User> getMe() async {
    final data = await _get('/api/auth/me');
    return User.fromJson(data as Map<String, dynamic>);
  }

  // Queries the Worker's update checker for the latest release. Returns the raw release payload; callers map it via [AppUpdateInfo].
  Future<Map<String, dynamic>> checkForUpdate({
    required String version,
    required String arch,
    String platform = 'android',
  }) async {
    return _post('/api/update/check', {
      'version': version,
      'arch': arch,
      'platform': platform,
    });
  }

  Future<List<UserProfile>> searchUsers(String query) async {
    final data = await _get('/api/users/search', params: {'q': query});
    final List<dynamic> rawList =
        data is List ? data : data['users'] as List<dynamic>? ?? const [];
    return rawList.map((u) {
      final map = u as Map<String, dynamic>;
      return UserProfile(
        id: (map['profile_id'] ?? map['id'] ?? '') as String,
        userId: map['id'] as String?,
        username: (map['username'] ?? '') as String,
        name: map['name'] as String?,
        avatarUrl: map['avatar_url'] as String?,
      );
    }).toList();
  }

  Future<Map<String, dynamic>> checkProfileUsernameAvailable(
    String username, {
    String? excludeProfileId,
  }) async {
    final data = await _get(
      '/api/profiles/username-available',
      params: {
        'username': username,
        if (excludeProfileId != null && excludeProfileId.isNotEmpty)
          'excludeProfileId': excludeProfileId,
      },
    );
    return data as Map<String, dynamic>;
  }

  Future<List<UserProfile>> getMyProfiles() async {
    final data = await _get('/api/users/me/profiles') as Map<String, dynamic>;
    final list = (data['profiles'] as List<dynamic>?) ?? const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(UserProfile.fromJson)
        .toList();
  }

  Future<UserProfile> createMyProfile({
    required String username,
    String? name,
    String? bioWork,
    String? bioText,
    String? basedIn,
  }) async {
    final data = await _post('/api/users/me/profiles', {
      'username': username,
      if (name != null) 'name': name,
      if (bioWork != null) 'bio_work': bioWork,
      if (bioText != null) 'bio_text': bioText,
      if (basedIn != null) 'based_in': basedIn,
    });
    return UserProfile.fromJson(data);
  }

  Future<UserProfile> getProfile(String profileId) async {
    final data = await _get('/api/profiles/$profileId') as Map<String, dynamic>;
    return UserProfile.fromJson(data);
  }

  Future<ProfilePagePayload> getProfilePage(String profileId) async {
    final data = await _get('/api/profiles/$profileId') as Map<String, dynamic>;
    final profile = UserProfile.fromJson(data);
    final rawFollowers =
        (data['initial_followers'] as List<dynamic>?) ?? const [];
    final rawFollowing =
        (data['initial_following'] as List<dynamic>?) ?? const [];
    final rawSuggested =
        (data['suggested_profiles'] as List<dynamic>?) ?? const [];
    return ProfilePagePayload(
      profile: profile,
      canViewFollowLists:
          data['can_view_follow_lists'] as bool? ?? !profile.isPrivate,
      initialFollowers: rawFollowers
          .whereType<Map<String, dynamic>>()
          .map(UserProfile.fromJson)
          .toList(),
      initialFollowing: rawFollowing
          .whereType<Map<String, dynamic>>()
          .map(UserProfile.fromJson)
          .toList(),
      suggestedProfiles: rawSuggested
          .whereType<Map<String, dynamic>>()
          .map(SuggestedProfile.fromJson)
          .toList(),
    );
  }

  Future<UserProfile> updateProfile(
    String profileId,
    Map<String, dynamic> fields,
  ) async {
    final data = await _patch('/api/profiles/$profileId', fields);
    return UserProfile.fromJson(data);
  }

  Future<UserProfile> uploadProfileAvatar(
    String profileId,
    Uint8List webpBytes,
  ) async {
    return _uploadProfileImage('/api/profiles/$profileId/avatar', webpBytes);
  }

  Future<UserProfile> uploadProfileBanner(
    String profileId,
    Uint8List webpBytes,
  ) async {
    return _uploadProfileImage('/api/profiles/$profileId/banner', webpBytes);
  }

  Future<UserProfile> deleteProfileAvatar(String profileId) =>
      _deleteProfileImage('/api/profiles/$profileId/avatar');

  Future<UserProfile> deleteProfileBanner(String profileId) =>
      _deleteProfileImage('/api/profiles/$profileId/banner');

  Future<UserProfile> _deleteProfileImage(String path) async {
    try {
      final resp = await _dio.delete<dynamic>(path);
      final map = _unwrap(resp);
      final profileMap = (map['profile'] as Map<String, dynamic>?) ?? map;
      return UserProfile.fromJson(profileMap);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<UserProfile> _uploadProfileImage(
    String path,
    Uint8List webpBytes,
  ) async {
    try {
      final resp = await _dio.post<dynamic>(
        path,
        data: Stream.fromIterable([webpBytes]),
        options: Options(
          headers: {
            'Content-Type': 'image/webp',
            'Content-Length': webpBytes.length,
          },
        ),
      );
      final map = _unwrap(resp);
      final profileMap = (map['profile'] as Map<String, dynamic>?) ?? map;
      return UserProfile.fromJson(profileMap);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<Map<String, dynamic>> followProfile(String profileId) =>
      _post('/api/profiles/$profileId/follow', const {});

  Future<Map<String, dynamic>> unfollowProfile(String profileId) async {
    try {
      final resp =
          await _dio.delete<dynamic>('/api/profiles/$profileId/follow');
      return _unwrap(resp);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<Map<String, dynamic>> removeFollower(String profileId) async {
    try {
      final resp =
          await _dio.delete<dynamic>('/api/profiles/$profileId/follower');
      return _unwrap(resp);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<FollowListPage> getProfileFollowers(
    String profileId, {
    String? cursor,
  }) =>
      _getFollowList('/api/profiles/$profileId/followers', cursor: cursor);

  Future<FollowListPage> getProfileFollowing(
    String profileId, {
    String? cursor,
  }) =>
      _getFollowList('/api/profiles/$profileId/following', cursor: cursor);

  Future<FollowListPage> getProfileMates(
    String profileId, {
    String? cursor,
  }) =>
      _getFollowList('/api/profiles/$profileId/mates', cursor: cursor);

  Future<FollowListPage> _getFollowList(String path, {String? cursor}) async {
    final data = await _get(
      path,
      params: {
        'limit': 10,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
    ) as Map<String, dynamic>;
    final raw = (data['profiles'] as List<dynamic>?) ?? const [];
    return FollowListPage(
      profiles: raw
          .whereType<Map<String, dynamic>>()
          .map(UserProfile.fromJson)
          .toList(),
      nextCursor: data['next_cursor'] as String?,
    );
  }

  Future<List<PendingRequest>> getPendingRequests({String? type}) async {
    final data = await _get(
      '/api/requests',
      params: {if (type != null) 'type': type},
    ) as Map<String, dynamic>;
    final raw = (data['requests'] as List<dynamic>?) ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(PendingRequest.fromJson)
        .toList();
  }

  Future<Map<String, dynamic>> sendMessageRequest({
    required String receiverProfileId,
    required String content,
  }) =>
      _post('/api/requests/message', {
        'receiverProfileId': receiverProfileId,
        'content': content,
      });

  Future<Map<String, dynamic>> respondToPendingRequest(
    String requestId, {
    required bool accept,
  }) =>
      _post('/api/requests/$requestId/respond', {
        'action': accept ? 'accept' : 'decline',
      });

  Future<Chat> createChatWithProfile(String profileId) async {
    final data = await _post('/api/chats', {
      'participantProfileId': profileId,
    });
    return Chat.fromJson(data);
  }

  // One seed REST payload: accepted chats + request queue in a single call. Used once after login; after that the inbox WebSocket keeps state fresh.
  Future<
      ({
        List<Chat> chats,
        bool chatsHasMore,
        int chatsNextOffset,
        List<Chat> requests,
        int requestsCount,
        List<Chat> blocked,
        Map<String, List<Message>> messages,
        List<NoteItem> notes,
        bool notesHasMore,
        int notesNextOffset,
        int flicksUnviewedCount,
        int flicksLatestReactionAt,
        List<FlickItem> flicks,
        bool notifications,
      })> getInbox({
    int chatsLimit = 10,
    int chatsOffset = 0,
    int notesLimit = 5,
    int notesOffset = 0,
    int flicksLimit = 5,
    String? include,
  }) async {
    final data = await _get('/api/inbox', params: {
      'chatsLimit': chatsLimit,
      'chatsOffset': chatsOffset,
      'notesLimit': notesLimit,
      'notesOffset': notesOffset,
      'flicksLimit': flicksLimit,
      if (include != null && include.isNotEmpty) 'include': include,
    });
    final map = data as Map<String, dynamic>;
    final chatsObj = map['chats'] as Map<String, dynamic>? ?? const {};
    final chats = ((chatsObj['items'] as List<dynamic>?) ?? const [])
        .map((c) => Chat.fromJson(c as Map<String, dynamic>))
        .toList();
    final requestsObj = map['requests'] as Map<String, dynamic>? ?? const {};
    final requests = ((requestsObj['items'] as List<dynamic>?) ?? const [])
        .map((r) => Chat.fromJson(r as Map<String, dynamic>))
        .toList();
    final blockedObj = map['blocked'] as Map<String, dynamic>? ?? const {};
    final blocked = ((blockedObj['items'] as List<dynamic>?) ?? const [])
        .map((b) => Chat.fromJson(b as Map<String, dynamic>))
        .toList();
    final rawMsgs = map['messages'] as Map<String, dynamic>? ?? const {};
    final messages = <String, List<Message>>{};
    rawMsgs.forEach((chatId, rawList) {
      if (rawList is List) {
        messages[chatId] = rawList
            .map((m) => Message.fromJson(m as Map<String, dynamic>))
            .toList();
      }
    });
    final notesObj = map['notes'] as Map<String, dynamic>? ?? const {};
    final notes = ((notesObj['items'] as List<dynamic>?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(NoteItem.fromJson)
        .toList();
    final flicksObj = map['flicks'] as Map<String, dynamic>? ?? const {};
    final flicks = ((flicksObj['items'] as List<dynamic>?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(FlickItem.fromJson)
        .toList();
    return (
      chats: chats,
      chatsHasMore: chatsObj['hasMore'] == true,
      chatsNextOffset:
          (chatsObj['nextOffset'] as num?)?.toInt() ?? (chatsOffset + chats.length),
      requests: requests,
      requestsCount: (requestsObj['count'] as num?)?.toInt() ?? requests.length,
      blocked: blocked,
      messages: messages,
      notes: notes,
      notesHasMore: notesObj['hasMore'] == true,
      notesNextOffset:
          (notesObj['nextOffset'] as num?)?.toInt() ?? (notesOffset + notes.length),
      flicksUnviewedCount: (flicksObj['unviewedCount'] as num?)?.toInt() ?? 0,
      flicksLatestReactionAt: (flicksObj['latestReactionAt'] as num?)?.toInt() ?? 0,
      flicks: flicks,
      notifications: map['notifications'] == true,
    );
  }

  Future<
      ({
        List<Chat> chats,
        List<Chat> requests,
        bool hasMore,
        Map<String, List<Message>> initialMessages,
      })> getChatSeed({
    int limit = 10,
    int offset = 0,
    bool includeMessages = true,
  }) async {
    final data = await _get('/api/chats', params: {
      'scope': 'all',
      'limit': limit,
      'offset': offset,
      if (includeMessages) 'includeMessages': '1',
    });
    final map = data as Map<String, dynamic>;
    final chats = ((map['chats'] as List<dynamic>?) ?? const [])
        .map((c) => Chat.fromJson(c as Map<String, dynamic>))
        .toList();
    final requests = ((map['requests'] as List<dynamic>?) ?? const [])
        .map((r) => Chat.fromJson(r as Map<String, dynamic>))
        .toList();
    final hasMore = map['hasMore'] == true;
    final rawInitial =
        map['initialMessages'] as Map<String, dynamic>? ?? const {};
    final initialMessages = <String, List<Message>>{};
    rawInitial.forEach((chatId, rawList) {
      if (rawList is List) {
        initialMessages[chatId] = rawList
            .map((m) => Message.fromJson(m as Map<String, dynamic>))
            .toList();
      }
    });
    return (
      chats: chats,
      requests: requests,
      hasMore: hasMore,
      initialMessages: initialMessages,
    );
  }

  // Inboxes list and message requests are the same projection , one merged endpoint. scope: 'inbox' (default) | 'requests' | 'all'.
  Future<List<Chat>> getChats({String scope = 'inbox'}) async {
    final data = await _get('/api/chats', params: {'scope': scope});
    final List<dynamic> rawList =
        data is List ? data : data['chats'] as List<dynamic>? ?? const [];
    return rawList
        .map((c) => Chat.fromJson(c as Map<String, dynamic>))
        .toList();
  }

  Future<List<Chat>> getMessageRequests() async {
    final data = await _get('/api/chats', params: {'scope': 'requests'});
    final List<dynamic> rows =
        data is List ? data : data['requests'] as List<dynamic>? ?? const [];
    return rows
        .map((row) => Chat.fromJson(row as Map<String, dynamic>))
        .toList();
  }

  // Accepts or rejects an incoming message request. Merged endpoint: PATCH /api/chats/:id/request
  Future<void> respondToMessageRequest(
    String chatId, {
    required bool accept,
  }) async {
    await _patch('/api/chats/$chatId/request', {
      'action': accept ? 'accept' : 'reject',
    });
  }

  Future<Chat> getChat(String chatId) async {
    final data = await _get('/api/chats/$chatId');
    return Chat.fromJson(data as Map<String, dynamic>);
  }

  Future<Chat> getOrCreateChat(String otherProfileId) async {
    final data =
        await _post('/api/chats', {'participantProfileId': otherProfileId});
    final payload = data['chat'] is Map<String, dynamic>
        ? data['chat'] as Map<String, dynamic>
        : data;
    return Chat.fromJson(payload);
  }

  Future<void> updateDisappearingTimer(
    String chatId,
    int timerSeconds,
  ) async {
    await _patch('/api/chats/$chatId/disappearing', {
      'timer': timerSeconds,
    });
  }

  Future<void> blockChat(String chatId) async {
    await _post('/api/chats/$chatId/block', const {});
  }

  Future<void> unblockChat(String chatId) async {
    await _delete('/api/chats/$chatId/block');
  }

  Future<void> restrictChat(String chatId) async {
    await _post('/api/chats/$chatId/restrict', const {});
  }

  Future<void> unrestrictChat(String chatId) async {
    await _delete('/api/chats/$chatId/restrict');
  }

  Future<void> pinMessage(String chatId, String messageId) async {
    await _post('/api/chats/$chatId/messages/$messageId/pin', const {});
  }

  Future<void> unpinMessage(String chatId, String messageId) async {
    await _delete('/api/chats/$chatId/messages/$messageId/pin');
  }

  Future<Map<String, dynamic>> getMessagesAround(
    String chatId,
    String messageId,
  ) async {
    final data = await _get('/api/chats/$chatId/messages/around/$messageId');
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  Future<Map<String, dynamic>> forwardMessageV2(
    String chatId, {
    required String id,
    required String recipientId,
    required String ciphertext,
    required String nonce,
    required String authTag,
    required int keyEpoch,
    String messageType = 'signal',
  }) async {
    return _post('/api/chats/$chatId/messages/forward', {
      'id': id,
      'encryptionVersion': 2,
      'recipientId': recipientId,
      'ciphertext': ciphertext,
      'nonce': nonce,
      'authTag': authTag,
      'keyEpoch': keyEpoch,
      'messageType': messageType,
      'isForwarded': true,
    });
  }

  String? lastMessagesHiddenReason;
  String? lastFlicksHiddenReason;

  Future<List<Message>> getMessages(
    String chatId, {
    int limit = 10,
    int? after,
    String? afterId,
    String? before,
    DateTime? beforeCreatedAt,
  }) async {
    final params = <String, dynamic>{'limit': limit};
    if (after != null) params['after'] = after;
    if (afterId != null) params['afterId'] = afterId;
    if (before != null) params['before'] = before;
    if (beforeCreatedAt != null) {
      // Enables pagination even if the cursor row was deleted remotely.
      params['beforeCreatedAt'] =
          beforeCreatedAt.millisecondsSinceEpoch ~/ 1000;
    }
    final data = await _get(
      '/api/chats/$chatId/messages',
      params: params,
    );
    if (data is Map) {
      lastMessagesHiddenReason = data['hiddenReason'] as String?;
    } else {
      lastMessagesHiddenReason = null;
    }
    final List<dynamic> rawList =
        data is List ? data : data['messages'] as List<dynamic>? ?? const [];
    return rawList
        .map((m) => Message.fromJson(m as Map<String, dynamic>))
        .toList();
  }

  Future<void> editMessageV2(
    String chatId,
    String messageId, {
    required String ciphertext,
    required String nonce,
    required String authTag,
    required int keyEpoch,
    required int version,
  }) async {
    await _patch('/api/chats/$chatId/messages/$messageId', {
      'encryptionVersion': 2,
      'ciphertext': ciphertext,
      'nonce': nonce,
      'authTag': authTag,
      'keyEpoch': keyEpoch,
      'version': version,
    });
  }

  // Unsend (retract for everyone). Only the original sender may call this.
  Future<void> unsendMessage(
    String chatId,
    String messageId,
  ) async {
    await _delete('/api/chats/$chatId/messages/$messageId');
  }

  Future<Map<String, dynamic>> sendMessageV2(
    String chatId, {
    required String id,
    required String recipientId,
    required Map<String, dynamic> envelope,
    String? replyToId,
    String messageType = 'signal',
  }) async {
    return _post(
      '/api/chats/$chatId/messages',
      {
        'id': id,
        'recipientId': recipientId,
        'messageType': messageType,
        if (replyToId != null && replyToId.isNotEmpty) 'replyToId': replyToId,
        ...envelope,
      },
    );
  }

  // React to a message with an emoji (or toggles it off if same emoji is tapped).
  Future<Map<String, dynamic>> sendReaction(
    String chatId,
    String messageId,
    String emoji,
  ) async {
    return _post(
      '/api/chats/$chatId/messages/$messageId/reaction',
      {'emoji': emoji},
    );
  }

  Future<void> deleteMessagesForMe(
    String chatId,
    List<String> messageIds,
  ) async {
    await _post(
      '/api/chats/$chatId/messages/delete-for-me',
      {'messageIds': messageIds},
    );
  }

  Future<Map<String, dynamic>> getAccountSummary() async {
    final data = await _get('/api/account');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> updateAccountDetails({
    String? accountName,
    String? dob,
    String? email,
  }) async {
    return _patch('/api/account/details', {
      if (accountName != null) 'account_name': accountName,
      if (dob != null) 'dob': dob,
      if (email != null) 'email': email,
    });
  }

  Future<Map<String, dynamic>> updateRecoveryEmail(
      String? recoveryEmail) async {
    return _patch('/api/account/recovery-email', {
      'recovery_email': recoveryEmail,
    });
  }

  Future<Map<String, dynamic>> requestAccountEmailVerification({
    required String target,
    String? email,
  }) async {
    return _post('/api/account/verify-email/request', {
      'target': target,
      if (email != null) 'email': email,
    });
  }

  Future<Map<String, dynamic>> confirmAccountEmailVerification({
    required String target,
    required String code,
  }) async {
    return _post('/api/account/verify-email/confirm', {
      'target': target,
      'code': code,
    });
  }

  Future<Map<String, dynamic>> requestPasswordChangeOtp(
      {String? target}) async {
    return _post('/api/account/password/request-otp', {
      if (target != null) 'target': target,
    });
  }

  Future<Map<String, dynamic>> changePasswordWithOtp({
    required String otp,
    required String newPassword,
  }) async {
    return _post('/api/account/password/change', {
      'otp': otp,
      'new_password': newPassword,
    });
  }

  Future<Map<String, dynamic>> exportAccountData() async {
    final data = await _get('/api/account/export');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> scheduleAccountReset() async {
    return _post('/api/account/schedule-reset', {});
  }

  Future<Map<String, dynamic>> cancelAccountReset() async {
    return _post('/api/account/cancel-reset', {});
  }

  Future<Map<String, dynamic>> scheduleAccountDeletion() async {
    return _post('/api/account/schedule-deletion', {});
  }

  Future<Map<String, dynamic>> cancelAccountDeletion() async {
    return _post('/api/account/cancel-deletion', {});
  }

  Future<void> revokeAccountSession(int sessionId) async {
    await _delete('/api/account/sessions/$sessionId');
  }

  Future<void> mountProfileOnDevice(String profileId, {int? sessionId}) async {
    await _post('/api/profiles/$profileId/mount', {
      if (sessionId != null) 'session_id': sessionId,
    });
  }

  Future<void> unmountProfileFromDevice(String profileId,
      {int? sessionId}) async {
    final query = sessionId != null ? '?session_id=$sessionId' : '';
    await _delete('/api/profiles/$profileId/mount$query');
  }

  Future<void> deactivateProfile(String profileId) async {
    await _post('/api/profiles/$profileId/deactivate', {});
  }

  Future<void> reactivateProfile(String profileId) async {
    await _post('/api/profiles/$profileId/reactivate', {});
  }

  Future<void> scheduleProfileDeletion(String profileId) async {
    await _post('/api/profiles/$profileId/schedule-deletion', {});
  }

  Future<void> cancelProfileDeletion(String profileId) async {
    await _post('/api/profiles/$profileId/cancel-deletion', {});
  }

  Future<void> transferProfileOwnership(
    String profileId, {
    required String targetEmail,
    required String password,
  }) async {
    await _post('/api/profiles/$profileId/transfer', {
      'target_email': targetEmail,
      'password': password,
    });
  }

  Future<Map<String, dynamic>> submitReport({
    required String targetType,
    required String targetId,
    required String reason,
    String? details,
    Map<String, dynamic>? context,
  }) async {
    final data = await _post('/api/v1/reports', {
      'targetType': targetType,
      'targetId': targetId,
      'reason': reason,
      if (details != null && details.isNotEmpty) 'details': details,
      if (context != null && context.isNotEmpty) 'context': context,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> requestPasswordOtp({String? target}) async {
    final data = await _post('/api/account/password/request-otp', {
      if (target != null && target.isNotEmpty) 'target': target,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> verifyPasswordOtp(String code) async {
    final data = await _post('/api/account/password/verify-otp', {
      'code': code,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> changePasswordWithCurrent({
    required String currentPassword,
    required String newPassword,
  }) async {
    final data = await _post('/api/account/password/change', {
      'currentPassword': currentPassword,
      'newPassword': newPassword,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> changePasswordWithProof({
    required String emailVerificationProof,
    required String newPassword,
  }) async {
    final data = await _post('/api/account/password/change', {
      'emailVerificationProof': emailVerificationProof,
      'newPassword': newPassword,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> requestForgotPasswordOtp({
    required String identifier,
    String? target,
  }) async {
    final data = await _post('/api/account/password/forgot/request-otp', {
      'identifier': identifier,
      if (target != null && target.isNotEmpty) 'target': target,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> verifyForgotPasswordOtp({
    required String identifier,
    required String code,
  }) async {
    final data = await _post('/api/account/password/forgot/verify-otp', {
      'identifier': identifier,
      'code': code,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> changeForgotPasswordWithProof({
    required String emailVerificationProof,
    required String newPassword,
  }) async {
    final data = await _post('/api/account/password/forgot/change', {
      'emailVerificationProof': emailVerificationProof,
      'newPassword': newPassword,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  // Builds the WebSocket URL for a given chat, appending the JWT token.
  Future<String> buildWsUrl(String chatId, {String? profileId}) async {
    final token = await _secureKeys.getJwt();
    final deviceHash = await DeviceFingerprintService.getDeviceRateLimitHash();
    final base = AppConstants.apiBaseUrl
        .replaceFirst('https://', 'wss://')
        .replaceFirst('http://', 'ws://');
    final encoded = Uri.encodeComponent(token ?? '');
    final profileParam = profileId != null ? '&profileId=$profileId' : '';
    return '$base/api/ws/$chatId?token=$encoded$profileParam&deviceHash=$deviceHash';
  }

  Future<String> buildGroupWsUrl(String groupId, {String? profileId}) async {
    final token = await _secureKeys.getJwt();
    final deviceHash = await DeviceFingerprintService.getDeviceRateLimitHash();
    final base = AppConstants.apiBaseUrl
        .replaceFirst('https://', 'wss://')
        .replaceFirst('http://', 'ws://');
    final encoded = Uri.encodeComponent(token ?? '');
    final profileParam = profileId != null ? '&profileId=$profileId' : '';
    return '$base/api/ws/groups/$groupId?token=$encoded$profileParam&deviceHash=$deviceHash';
  }

  Future<String> buildInboxWsUrl() async {
    final token = await _secureKeys.getJwt();
    final base = AppConstants.apiBaseUrl
        .replaceFirst('https://', 'wss://')
        .replaceFirst('http://', 'ws://');
    final encoded = Uri.encodeComponent(token ?? '');
    return '$base/api/ws/inbox?token=$encoded';
  }

  Future<dynamic> _get(
    String path, {
    Map<String, dynamic>? params,
  }) async {
    try {
      final resp = await _dio.get<dynamic>(path, queryParameters: params);
      return resp.data;
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body,
  ) async {
    try {
      final resp = await _dio.post<dynamic>(path, data: jsonEncode(body));
      return _unwrap(resp);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<Map<String, dynamic>> _patch(
    String path,
    Map<String, dynamic> body,
  ) async {
    try {
      final resp = await _dio.patch<dynamic>(path, data: jsonEncode(body));
      return _unwrap(resp);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<void> _delete(String path) async {
    try {
      await _dio.delete<dynamic>(path);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Map<String, dynamic> _unwrap(Response<dynamic> resp) {
    final data = resp.data;
    if (data is Map<String, dynamic>) return data;
    return {};
  }

  FlexiyoException _mapDioError(DioException e) {
    final status = e.response?.statusCode;
    dynamic data = e.response?.data;
    if (data is String) {
      final trimmed = data.trim();
      if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        try {
          data = jsonDecode(trimmed);
        } catch (_) {}
      }
    }
    final map = data is Map ? data : null;
    final rawError = map?['error'];
    String? extracted;
    if (rawError is Map) {
      extracted = rawError['message']?.toString() ?? rawError['error']?.toString();
    } else if (rawError != null && rawError.toString().trim().isNotEmpty) {
      extracted = rawError.toString().trim();
    }
    extracted ??= map?['message']?.toString().trim();
    final fallback = (e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout)
        ? 'Request timed out. Please try again.'
        : e.type == DioExceptionType.connectionError
            ? 'Network unavailable. Check your connection.'
            : 'Something went wrong. Please try again.';
    final message = (extracted != null && extracted.isNotEmpty) ? extracted : fallback;
    final code = map?['code']?.toString() ??
        (rawError is Map ? rawError['code']?.toString() : null);

    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionError) {
      return NetworkException(message);
    }
    if (status == 429 || code == 'RATE_LIMITED') {
      final retryAfterMs = (map?['retryAfterMs'] as num?)?.toInt() ?? 5000;
      return RateLimitException(message, retryAfterMs: retryAfterMs);
    }
    if (status == 403 && code == 'EMAIL_VERIFICATION_REQUIRED') {
      return EmailVerificationRequiredException(message);
    }
    if (status == 401 || status == 403) {
      return UnauthorizedException(message);
    }
    if (status == 404) return NotFoundException(message);
    return ApiException(message, statusCode: status);
  }

  Future<Map<String, dynamic>> markChatRead(String chatId) {
    return _post('/api/chats/$chatId/read', const {});
  }

  Future<List<FlickItem>> getFlicks({int? deviceId}) async {
    try {
      final resp = await _dio.get<dynamic>(
        '/api/flicks',
        options: deviceId != null
            ? Options(headers: {'X-Device-Id': deviceId.toString()})
            : null,
      );
      final data = _unwrap(resp);
      lastFlicksHiddenReason = data['hiddenReason'] as String?;
      final raw = data['flicks'];
      if (raw is! List) return const [];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(FlickItem.fromJson)
          .toList();
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<List<FlickItem>> getMyFlicks({int? deviceId}) async {
    try {
      final resp = await _dio.get<dynamic>(
        '/api/flicks/mine',
        options: deviceId != null
            ? Options(headers: {'X-Device-Id': deviceId.toString()})
            : null,
      );
      final data = _unwrap(resp);
      lastFlicksHiddenReason = data['hiddenReason'] as String?;
      final raw = data['flicks'];
      if (raw is! List) return const [];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(FlickItem.fromJson)
          .toList();
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<List<CloseFriendCandidate>> getCloseFriends() async {
    try {
      final resp = await _dio.get<dynamic>('/api/close-friends');
      final data = _unwrap(resp);
      final raw = data['friends'];
      if (raw is! List) return const [];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(CloseFriendCandidate.fromJson)
          .toList();
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<void> setCloseFriends(List<String> profileIds) async {
    try {
      await _dio.put<dynamic>(
        '/api/close-friends',
        data: <String, dynamic>{'profileIds': profileIds},
      );
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<Map<String, dynamic>> getFeedKeyTargets({
    String scope = 'friends',
    int? deviceId,
  }) async {
    try {
      final resp = await _dio.get<dynamic>(
        '/api/feed-key/targets',
        queryParameters: {'scope': scope},
        options: deviceId != null
            ? Options(headers: {'X-Device-Id': deviceId.toString()})
            : null,
      );
      return _unwrap(resp);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<void> publishFeedKey({
    String scope = 'friends',
    required int epoch,
    required List<Map<String, dynamic>> envelopes,
    int? deviceId,
  }) async {
    try {
      await _dio.post<dynamic>(
        '/api/feed-key/publish',
        data: <String, dynamic>{
          'scope': scope,
          'epoch': epoch,
          'envelopes': envelopes,
        },
        options: deviceId != null
            ? Options(headers: {'X-Device-Id': deviceId.toString()})
            : null,
      );
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<FlickItem> uploadFlick({
    required Uint8List bytes,
    required FlickCameraView cameraView,
    FlickAudienceScope scope = FlickAudienceScope.friends,
    FlickViewPolicy viewPolicy = FlickViewPolicy.once,
    String? caption,
    String mimeType = 'image/jpeg',
    String? id,
    int encryptionVersion = 1,
    int keyEpoch = 0,
    String? mediaNonce,
    String? mediaAuthTag,
    String? captionCiphertext,
    String? captionNonce,
    String? captionAuthTag,
  }) async {
    try {
      if (encryptionVersion == 2) {
        final form = FormData.fromMap(<String, dynamic>{
          'file': MultipartFile.fromBytes(
            bytes,
            filename: 'flick.enc',
            contentType: DioMediaType.parse('application/octet-stream'),
          ),
          if (id != null) 'id': id,
          'scope': scope.apiValue,
          'cameraView': cameraView.apiValue,
          'encryptionVersion': '2',
          'keyEpoch': keyEpoch.toString(),
          if (mediaNonce != null) 'mediaNonce': mediaNonce,
          if (mediaAuthTag != null) 'mediaAuthTag': mediaAuthTag,
          if (captionCiphertext != null) 'captionCiphertext': captionCiphertext,
          if (captionNonce != null) 'captionNonce': captionNonce,
          if (captionAuthTag != null) 'captionAuthTag': captionAuthTag,
        });
        final resp = await _dio.post<dynamic>('/api/flicks', data: form);
        return FlickItem.fromJson(_unwrap(resp));
      }
      final resp = await _dio.post<dynamic>(
        '/api/flicks',
        queryParameters: {
          'scope': scope.apiValue,
          'cameraView': cameraView.apiValue,
          if (caption != null && caption.trim().isNotEmpty)
            'caption': caption.trim(),
        },
        data: bytes,
        options: Options(contentType: mimeType),
      );
      return FlickItem.fromJson(_unwrap(resp));
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<void> recordFlickView(String flickId, {String? reaction}) async {
    await _post(
      '/api/flicks/$flickId/view',
      reaction != null && reaction.isNotEmpty
          ? <String, dynamic>{'reaction': reaction}
          : const <String, dynamic>{},
    );
  }

  Future<void> reactToFlick(String flickId, String reaction) async {
    await _post('/api/flicks/$flickId/react', <String, dynamic>{
      'reaction': reaction,
    });
  }

  Future<void> deleteFlick(String flickId) async {
    await _delete('/api/flicks/$flickId');
  }

  Future<void> updateFlickCaption(
    String flickId,
    String caption, {
    String? captionCiphertext,
    String? captionNonce,
    String? captionAuthTag,
    int? keyEpoch,
  }) async {
    if (captionCiphertext != null || captionNonce != null) {
      await _patch('/api/flicks/$flickId', <String, dynamic>{
        'captionCiphertext': captionCiphertext,
        'captionNonce': captionNonce,
        'captionAuthTag': captionAuthTag,
        if (keyEpoch != null) 'keyEpoch': keyEpoch,
      });
      return;
    }
    await _patch('/api/flicks/$flickId', <String, dynamic>{
      'caption': caption.trim(),
    });
  }

  Future<Uint8List> fetchFlickImageBytes(String flickUrl) async {
    try {
      final resp = await _dio.get<List<int>>(
        flickUrl,
        options: Options(responseType: ResponseType.bytes),
      );
      return Uint8List.fromList(resp.data ?? const []);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<({List<NoteItem> notes, bool hasMore, int nextOffset})> getNotesPage({
    int limit = 5,
    int offset = 0,
  }) async {
    try {
      final resp = await _dio.get<dynamic>(
        '/api/notes',
        queryParameters: {'limit': limit, 'offset': offset},
      );
      final data = _unwrap(resp);
      final raw = data['notes'];
      final notes = raw is List
          ? raw
              .whereType<Map<String, dynamic>>()
              .map(NoteItem.fromJson)
              .toList()
          : const <NoteItem>[];
      return (
        notes: notes,
        hasMore: data['hasMore'] == true,
        nextOffset: (data['nextOffset'] as num?)?.toInt() ?? (offset + notes.length),
      );
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<List<NoteItem>> getNotes() async => (await getNotesPage()).notes;

  Future<NoteItem> createNote({
    String? text,
    String? color,
    Map<String, dynamic>? music,
    String audience = 'friends',
  }) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/notes',
        data: <String, dynamic>{
          'text': text,
          'color': color,
          'music': music,
          'audience': audience,
        },
      );
      final data = _unwrap(resp);
      return NoteItem.fromJson(data);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<NotePreview?> getNotePreview(String noteId) async {
    try {
      final resp = await _dio.get<dynamic>('/api/notes/$noteId');
      final data = _unwrap(resp);
      return NotePreview.fromJson(data);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 404 || status == 403 || status == 410) return null;
      throw _mapDioError(e);
    }
  }

  Future<void> deleteNote(String noteId) async {
    try {
      await _dio.delete<dynamic>('/api/notes/$noteId');
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<bool> likeNote(String noteId) async {
    try {
      final resp = await _dio.post<dynamic>('/api/notes/$noteId/like');
      final data = _unwrap(resp);
      return data['likedByMe'] == true;
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<bool> unlikeNote(String noteId) async {
    try {
      final resp = await _dio.delete<dynamic>('/api/notes/$noteId/like');
      final data = _unwrap(resp);
      return data['likedByMe'] == true;
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<({List<NoteLiker> likes, bool hasMore, int nextOffset})>
      getNoteLikesPage(
    String noteId, {
    int limit = 10,
    int offset = 0,
  }) async {
    try {
      final resp = await _dio.get<dynamic>(
        '/api/notes/$noteId/likes',
        queryParameters: {'limit': limit, 'offset': offset},
      );
      final data = _unwrap(resp);
      final raw = data['likes'];
      final likes = raw is List
          ? raw
              .whereType<Map<String, dynamic>>()
              .map(NoteLiker.fromJson)
              .toList()
          : const <NoteLiker>[];
      return (
        likes: likes,
        hasMore: data['hasMore'] == true,
        nextOffset:
            (data['nextOffset'] as num?)?.toInt() ?? (offset + likes.length),
      );
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<List<NoteLiker>> getNoteLikes(String noteId) async =>
      (await getNoteLikesPage(noteId)).likes;
}

final apiServiceProvider = Provider<ApiService>((ref) {
  final secureKeys = ref.watch(secureKeysProvider);
  return ApiService(
    secureKeys,
    onServerRejected: ref.read(authProvider.notifier).invalidateSession,
  );
});
