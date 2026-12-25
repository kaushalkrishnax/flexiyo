import 'package:flexiyo/models/private_feed_reply.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/providers/chat/chat_room_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<String> ensureDirectChatId(WidgetRef ref, String targetProfileId) async {
  final existing = ref.read(chatsProvider).chats;
  for (final chat in existing) {
    if (chat.otherProfileId == targetProfileId) {
      return chat.id;
    }
  }
  final created =
      await ref.read(apiServiceProvider).createChatWithProfile(targetProfileId);
  return created.id;
}

Future<String> sendPrivateFeedReply({
  required WidgetRef ref,
  required String recipientProfileId,
  required String type,
  required String contentId,
  required int createdAt,
  required int expiresAt,
  required String replyText,
}) async {
  final chatId = await ensureDirectChatId(ref, recipientProfileId);
  final payload = PrivateFeedReplyPayload(
    type: type,
    contentId: contentId,
    createdAt: createdAt,
    expiresAt: expiresAt,
    replyText: replyText.trim(),
  );
  await ref.read(chatProvider(chatId).notifier).sendMessage(payload.encode());
  return chatId;
}
