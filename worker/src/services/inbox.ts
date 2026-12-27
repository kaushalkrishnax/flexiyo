import type { Env } from '../types.js';
import { postChatRoomJson } from '../utils/durableObject.js';

// * Inbox fan out: pushes lightweight "chat list changed" events to each user's persistent inbox Durable Object (`inbox:<userId>`). Clients keep exactly one inbox WebSocket open and stay in sync purely from these events , no polling.

export type InboxEvent =
  | {
      type: 'inbox_message';
      chatId: string;
      senderId: string;
      preview: string;
      lastMessageAt: number;
      isIncoming?: boolean;
    }
  | {
      // * Full upsert row for the chats list (creation, status flips, settings).
      type: 'chat_upsert';
      chat: Record<string, unknown>;
    }
  | {
      type: 'chat_removed';
      chatId: string;
    }
  | {
      type: 'unread_reset';
      chatId: string;
    }
  | {
      type: 'chat_refresh';
      chatId: string;
    }
  | {
      type: 'call_signal';
      signalType: string;
      callId: string;
      chatId: string;
      callType: 'voice' | 'video';
      senderProfileId: string;
      senderUserId: string;
      callerUsername: string;
      callerDisplayName: string;
      callerAvatarUrl: string;
      reason: string;
      sdp: string;
      sdpType: string;
      ts: number;
    };

// * Fire and forget fan out. Failures are swallowed on purpose , the chats list stays repairable via the REST seed (pull to refresh / app resume resync), so a dropped inbox event must never fail the original request.
export async function notifyInboxes(
  env: Env,
  userIds: string[],
  // * Called per recipient so events can be personalised (e.g. isIncoming).
  buildEvents: (userId: string) => InboxEvent[],
): Promise<Set<string>> {
  const userEvents: Array<{ userId: string; events: InboxEvent[] }> = userIds
    .map((userId) => ({ userId, events: buildEvents(userId) }));

  const results = await Promise.allSettled(
    userEvents.flatMap(({ userId, events }) => {
      if (events.length === 0) return [];
      // One request per user carrying all events, rather than one per event.
      return [
        postChatRoomJson(env, `inbox:${userId}`, '/broadcast', { events }).then(async (response) => ({
          userId,
          delivered: response.ok
              ? Number(((await response.json()) as { delivered?: number }).delivered ?? 0)
              : 0,
        })),
      ];
    }),
  );

  return new Set(
    results
      .filter((result): result is PromiseFulfilledResult<{ userId: string; delivered: number }> =>
        result.status === 'fulfilled' && result.value.delivered > 0)
      .map((result) => result.value.userId),
  );
}
