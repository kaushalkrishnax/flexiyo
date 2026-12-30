import 'package:flexiyo/models/note.dart';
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
  NoteItem? note,
}) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final chatId = await ensureDirectChatId(ref, recipientProfileId);
  final payload = PrivateFeedReplyPayload(
    type: type,
    contentId: contentId,
    createdAt: createdAt,
    expiresAt: expiresAt,
    replyText: replyText.trim(),
    noteText: note?.text,
    noteColor: note?.color,
    noteMusic: note?.music?.toJson(),
    noteAuthorId: note?.userId,
    noteAuthorUsername: note?.username,
    noteAuthorName: note?.name,
    noteAuthorAvatarUrl: note?.avatarUrl,
    noteAudience: note?.audience.apiValue,
  );
  // Keep autoDispose chatProvider alive for the full async send pipeline.
  final sub = container.listen(chatProvider(chatId), (_, __) {});
  try {
    await container
        .read(chatProvider(chatId).notifier)
        .sendMessage(payload.encode());
  } finally {
    sub.close();
  }
  return chatId;
}
