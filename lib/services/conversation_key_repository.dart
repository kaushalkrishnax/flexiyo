import 'package:flexiyo/services/api_service.dart';

class ChatKeyRepository {
  ChatKeyRepository(this._api);

  final ApiService _api;

  Future<Map<String, dynamic>> getEpochs(String chatId) =>
      _api.fetchChatKeyEpochs(chatId);

  Future<List<Map<String, dynamic>>> getDeviceKeys(String userId) =>
      _api.fetchChatDeviceKeys(userId);

  Future<Map<String, dynamic>> getEnvelopes(
    String chatId, {
    int? epoch,
  }) =>
      _api.fetchChatKeyEnvelopes(chatId, epoch: epoch);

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
