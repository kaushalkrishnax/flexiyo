import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/models/conversation.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/models/user.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/device_fingerprint_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Dio HTTP client for the Flexiyo backend; attaches the JWT to every request.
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
          if (status == 401) {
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

  /// Registers this device's FCM token so background notifications reach it.
  Future<void> registerPushToken(String token,
      {required String platform}) async {
    await _post('/api/push/register', {'token': token, 'platform': platform});
  }

  /// Removes this device's token on sign-out.
  Future<void> unregisterPushToken(String token) async {
    await _post('/api/push/unregister', {'token': token});
  }

  Future<Map<String, dynamic>> registerConversationKeyDevice({
    required String installationId,
    required String identityPublicKey,
    String? sessionDeviceHash,
  }) =>
      _post('/api/devices/v2/register', {
        'installationId': installationId,
        'identityPublicKey': identityPublicKey,
        if (sessionDeviceHash != null) 'sessionDeviceHash': sessionDeviceHash,
      });

  Future<List<Map<String, dynamic>>> fetchConversationDeviceKeys(
    String userId,
  ) async {
    final data = await _get('/api/devices/identity-keys/$userId')
        as Map<String, dynamic>;
    return ((data['devices'] as List<dynamic>?) ?? const [])
        .cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> fetchConversationKeyEpochs(
    String conversationId,
  ) async =>
      await _get('/api/conversations/$conversationId/key-epochs')
          as Map<String, dynamic>;

  Future<Map<String, dynamic>> publishConversationKeyEpoch({
    required String conversationId,
    required int epoch,
    required List<Map<String, dynamic>> envelopes,
  }) =>
      _post('/api/conversations/$conversationId/key-epochs', {
        'epoch': epoch,
        'envelopes': envelopes,
      });

  Future<Map<String, dynamic>> addConversationKeyEnvelopes({
    required String conversationId,
    required int epoch,
    required List<Map<String, dynamic>> envelopes,
  }) =>
      _post('/api/conversations/$conversationId/key-envelopes', {
        'epoch': epoch,
        'envelopes': envelopes,
      });

  Future<Map<String, dynamic>> fetchConversationKeyEnvelopes(
    String conversationId, {
    int? epoch,
  }) async =>
      await _get(
        '/api/conversations/$conversationId/key-envelopes',
        params: epoch == null ? null : {'epoch': epoch},
      ) as Map<String, dynamic>;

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

  Future<void> revokeDevice(int deviceId) => _delete('/api/devices/$deviceId');

  Future<void> logout() => _post('/api/auth/logout', const {});

  Future<User> getMe() async {
    final data = await _get('/api/auth/me');
    return User.fromJson(data as Map<String, dynamic>);
  }

  /// Queries the Worker's update checker for the latest release.
  ///
  /// Returns the raw release payload; callers map it via [AppUpdateInfo].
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
      final resp = await _dio.delete<dynamic>('/api/profiles/$profileId/follow');
      return _unwrap(resp);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<Map<String, dynamic>> removeFollower(String profileId) async {
    try {
      final resp = await _dio.delete<dynamic>('/api/profiles/$profileId/follower');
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
        'limit': 20,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
    ) as Map<String, dynamic>;
    final raw = (data['profiles'] as List<dynamic>?) ?? const [];
    return FollowListPage(
      profiles:
          raw.whereType<Map<String, dynamic>>().map(UserProfile.fromJson).toList(),
      nextCursor: data['next_cursor'] as String?,
    );
  }

  Future<Conversation> createConversationWithProfile(String profileId) async {
    final data = await _post('/api/conversations', {
      'participantProfileId': profileId,
    });
    return Conversation.fromJson(data);
  }

  /// One-seed REST payload: accepted chats + request queue in a single call.
  /// Used once after login; after that the inbox WebSocket keeps state fresh.
  Future<({List<Conversation> conversations, List<Conversation> requests})>
      getConversationSeed() async {
    final data = await _get('/api/conversations', params: {'scope': 'all'});
    final map = data as Map<String, dynamic>;
    final conversations = ((map['conversations'] as List<dynamic>?) ?? const [])
        .map((c) => Conversation.fromJson(c as Map<String, dynamic>))
        .toList();
    final requests = ((map['requests'] as List<dynamic>?) ?? const [])
        .map((r) => Conversation.fromJson(r as Map<String, dynamic>))
        .toList();
    return (conversations: conversations, requests: requests);
  }

  /// Inboxes list and message requests are the same projection — one merged
  /// endpoint. scope: 'inbox' (default) | 'requests' | 'all'.
  Future<List<Conversation>> getConversations({String scope = 'inbox'}) async {
    final data = await _get('/api/conversations', params: {'scope': scope});
    final List<dynamic> rawList = data is List
        ? data
        : data['conversations'] as List<dynamic>? ?? const [];
    return rawList
        .map((c) => Conversation.fromJson(c as Map<String, dynamic>))
        .toList();
  }

  Future<List<Conversation>> getMessageRequests() async {
    final data =
        await _get('/api/conversations', params: {'scope': 'requests'});
    final List<dynamic> rows =
        data is List ? data : data['requests'] as List<dynamic>? ?? const [];
    return rows
        .map((row) => Conversation.fromJson(row as Map<String, dynamic>))
        .toList();
  }

  /// Accepts or rejects an incoming message request.
  /// Merged endpoint: PATCH /api/conversations/:id/request
  Future<void> respondToMessageRequest(
    String conversationId, {
    required bool accept,
  }) async {
    await _patch('/api/conversations/$conversationId/request', {
      'action': accept ? 'accept' : 'reject',
    });
  }

  Future<Conversation> getConversation(String conversationId) async {
    final data = await _get('/api/conversations/$conversationId');
    return Conversation.fromJson(data as Map<String, dynamic>);
  }

  Future<Conversation> getOrCreateConversation(String otherUserId) async {
    final data =
        await _post('/api/conversations', {'participantId': otherUserId});
    final payload = data['conversation'] is Map<String, dynamic>
        ? data['conversation'] as Map<String, dynamic>
        : data;
    return Conversation.fromJson(payload);
  }

  Future<void> updateDisappearingTimer(
    String conversationId,
    int timerSeconds,
  ) async {
    await _patch('/api/conversations/$conversationId/disappearing', {
      'timer': timerSeconds,
    });
  }

  Future<void> blockConversation(String conversationId) async {
    await _post('/api/conversations/$conversationId/block', const {});
  }

  Future<void> unblockConversation(String conversationId) async {
    await _delete('/api/conversations/$conversationId/block');
  }

  Future<List<Message>> getMessages(
    String conversationId, {
    int limit = 10,
    int? after,
    String? before,
    DateTime? beforeCreatedAt,
  }) async {
    final params = <String, dynamic>{'limit': limit};
    if (after != null) params['after'] = after;
    if (before != null) params['before'] = before;
    if (beforeCreatedAt != null) {
      // Lets the Worker paginate when the cursor row has since expired or been
      // deleted server-side.
      params['beforeCreatedAt'] = beforeCreatedAt.millisecondsSinceEpoch ~/ 1000;
    }
    final data = await _get(
      '/api/conversations/$conversationId/messages',
      params: params,
    );
    final List<dynamic> rawList =
        data is List ? data : data['messages'] as List<dynamic>? ?? const [];
    return rawList
        .map((m) => Message.fromJson(m as Map<String, dynamic>))
        .toList();
  }

  Future<void> editMessageV2(
    String conversationId,
    String messageId, {
    required String ciphertext,
    required String nonce,
    required String authTag,
    required int keyEpoch,
    required int version,
  }) async {
    await _patch('/api/conversations/$conversationId/messages/$messageId', {
      'encryptionVersion': 2,
      'ciphertext': ciphertext,
      'nonce': nonce,
      'authTag': authTag,
      'keyEpoch': keyEpoch,
      'version': version,
    });
  }

  /// Unsend (retract for everyone). Only the original sender may call this.
  Future<void> unsendMessage(
    String conversationId,
    String messageId,
  ) async {
    await _delete('/api/conversations/$conversationId/messages/$messageId');
  }

  /// React to a message with an emoji (or toggles it off if same emoji is tapped).
  Future<Map<String, dynamic>> sendReaction(
    String conversationId,
    String messageId,
    String emoji,
  ) async {
    return _post(
      '/api/conversations/$conversationId/messages/$messageId/reaction',
      {'emoji': emoji},
    );
  }

  Future<void> deleteMessagesForMe(
    String conversationId,
    List<String> messageIds,
  ) async {
    await _post(
      '/api/conversations/$conversationId/messages/delete-for-me',
      {'messageIds': messageIds},
    );
  }

  /// Builds the WebSocket URL for a given conversation, appending the JWT token.
  Future<String> buildWsUrl(String conversationId) async {
    final token = await _secureKeys.getJwt();
    final deviceHash = await DeviceFingerprintService.getDeviceRateLimitHash();
    final base = AppConstants.apiBaseUrl
        .replaceFirst('https://', 'wss://')
        .replaceFirst('http://', 'ws://');
    final encoded = Uri.encodeComponent(token ?? '');
    return '$base/api/ws/$conversationId?token=$encoded&deviceHash=$deviceHash';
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
    final data = e.response?.data;
    final map = data is Map ? data : null;
    final message =
        map?['error']?.toString() ?? e.message ?? 'Request failed';
    final code = map?['code']?.toString();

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

  Future<Map<String, dynamic>> markConversationRead(String conversationId) {
    return _post('/api/conversations/$conversationId/read', const {});
  }
}

final apiServiceProvider = Provider<ApiService>((ref) {
  final secureKeys = ref.watch(secureKeysProvider);
  return ApiService(
    secureKeys,
    onServerRejected: ref.read(authProvider.notifier).invalidateSession,
  );
});
