import 'package:flexiyo/services/api_service.dart';

class ChatKeyRepository {
  ChatKeyRepository(this._api);

  final ApiService _api;
  final Map<String, Future<Map<String, dynamic>>> _envelopesInFlight = {};
  final Map<String, Future<Map<String, dynamic>>> _epochsInFlight = {};
  final Map<String, Future<List<Map<String, dynamic>>>> _deviceKeysInFlight =
      {};

  Future<Map<String, dynamic>> getEpochs(String chatId) {
    final existing = _epochsInFlight[chatId];
    if (existing != null) return existing;
    final future = _api.fetchChatKeyEpochs(chatId).whenComplete(() {
      _epochsInFlight.remove(chatId);
    });
    _epochsInFlight[chatId] = future;
    return future;
  }

  Future<List<Map<String, dynamic>>> getDeviceKeys(String userId) {
    final existing = _deviceKeysInFlight[userId];
    if (existing != null) return existing;
    final future = _api.fetchChatDeviceKeys(userId).whenComplete(() {
      _deviceKeysInFlight.remove(userId);
    });
    _deviceKeysInFlight[userId] = future;
    return future;
  }

  Future<Map<String, dynamic>> getEnvelopes(
    String chatId, {
    int? epoch,
  }) {
    final key = '$chatId:${epoch ?? 'latest'}';
    final existing = _envelopesInFlight[key];
    if (existing != null) return existing;
    final future =
        _api.fetchChatKeyEnvelopes(chatId, epoch: epoch).whenComplete(() {
      _envelopesInFlight.remove(key);
    });
    _envelopesInFlight[key] = future;
    return future;
  }

  Future<Map<String, dynamic>> getEnvelopesBatch(
    List<({String chatId, int? epoch})> items,
  ) {
    if (items.isEmpty) {
      return Future.value(const {'envelopes': [], 'currentEpochs': {}});
    }
    return _api.fetchChatKeyEnvelopesBatch(items);
  }

  Future<void> publishEpoch({
    required String chatId,
    required int epoch,
    required List<Map<String, dynamic>> envelopes,
  }) async {
    await _api.publishChatKeyEpoch(
      chatId: chatId,
      epoch: epoch,
      envelopes: envelopes,
    );
  }

  Future<void> addEnvelopes({
    required String chatId,
    required int epoch,
    required List<Map<String, dynamic>> envelopes,
  }) async {
    if (envelopes.isEmpty) return;
    await _api.addChatKeyEnvelopes(
      chatId: chatId,
      epoch: epoch,
      envelopes: envelopes,
    );
  }
}
