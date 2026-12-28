import type { RealtimeBroadcastResult, RealtimePort } from '../ports/realtime.port.js';

function isRetryableDoError(error: unknown): boolean {
  if (typeof error !== 'object' || error === null) return false;
  const record = error as { durableObjectReset?: unknown; retryable?: unknown };
  return record.durableObjectReset === true || record.retryable === true;
}

export async function postRoomJson(
  namespace: DurableObjectNamespace,
  roomName: string,
  path: string,
  payload: unknown,
): Promise<Response> {
  const body = JSON.stringify(payload);
  const url = `https://internal${path}`;
  for (let attempt = 0; attempt < 2; attempt += 1) {
    const stub = namespace.get(namespace.idFromName(roomName));
    try {
      return await stub.fetch(
        new Request(url, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body,
        }),
      );
    } catch (error) {
      if (attempt === 0 && isRetryableDoError(error)) continue;
      throw error;
    }
  }
  throw new Error('Unreachable DO fetch retry state');
}

export class DurableObjectRealtimeAdapter implements RealtimePort {
  constructor(private readonly chatRoom: DurableObjectNamespace) {}

  async broadcastToRoom(roomName: string, events: unknown[]): Promise<RealtimeBroadcastResult> {
    if (events.length === 0) return { ok: true, delivered: 0 };
    const response = await postRoomJson(this.chatRoom, roomName, '/broadcast', { events });
    if (!response.ok) {
      return { ok: false, delivered: 0 };
    }
    const body = (await response.json().catch(() => null)) as { delivered?: number } | null;
    return { ok: true, delivered: Number(body?.delivered ?? 0) };
  }

  async disconnectDevice(roomName: string, userId: string, deviceId: number): Promise<void> {
    await postRoomJson(this.chatRoom, roomName, '/disconnect-device', { userId, deviceId });
  }

  async notifyInboxes<TEvent>(
    userIds: string[],
    buildEvents: (userId: string) => TEvent[],
  ): Promise<Set<string>> {
    const userEvents = userIds.map((userId) => ({ userId, events: buildEvents(userId) }));
    const results = await Promise.allSettled(
      userEvents.flatMap(({ userId, events }) => {
        if (events.length === 0) return [];
        return [
          this.broadcastToRoom(`inbox:${userId}`, events).then((res) => ({
            userId,
            delivered: res.ok ? res.delivered : 0,
          })),
        ];
      }),
    );

    return new Set(
      results
        .filter(
          (result): result is PromiseFulfilledResult<{ userId: string; delivered: number }> =>
            result.status === 'fulfilled' && result.value.delivered > 0,
        )
        .map((result) => result.value.userId),
    );
  }
}
