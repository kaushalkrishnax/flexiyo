export interface MessageRateLimitResult {
  allowed: boolean;
  retryAfterMs?: number;
  reason?: 'user_surge' | 'device_surge' | 'chat_burst' | 'duplicate_payload';
}

const SURGE_10S_LIMIT = 15;
const SURGE_10S_WINDOW_MS = 10_000;
const SURGE_60S_LIMIT = 60;
const SURGE_60S_WINDOW_MS = 60_000;

const CHAT_BURST_LIMIT = 5;
const CHAT_BURST_WINDOW_MS = 5_000;

const DUPLICATE_LIMIT = 3;
const DUPLICATE_WINDOW_MS = 30_000;

const SWEEP_INTERVAL_MS = 60_000;

function pruneAndCheck(
  map: Map<string, number[]>,
  key: string,
  now: number,
  windowMs: number,
  limit: number,
): { allowed: boolean; retryAfterMs: number } {
  const existing = map.get(key) ?? [];
  const cutoff = now - windowMs;
  const active = existing.filter((ts) => ts > cutoff);
  if (active.length >= limit) {
    map.set(key, active);
    const oldest = active[0];
    return { allowed: false, retryAfterMs: Math.max(100, oldest + windowMs - now) };
  }
  active.push(now);
  map.set(key, active);
  return { allowed: true, retryAfterMs: 0 };
}

function peekCheck(
  map: Map<string, number[]>,
  key: string,
  now: number,
  windowMs: number,
  limit: number,
): { allowed: boolean; retryAfterMs: number } {
  const existing = map.get(key);
  if (!existing || existing.length === 0) return { allowed: true, retryAfterMs: 0 };
  const cutoff = now - windowMs;
  const active = existing.filter((ts) => ts > cutoff);
  if (active.length === 0) {
    map.delete(key);
    return { allowed: true, retryAfterMs: 0 };
  }
  if (active.length >= limit) {
    return { allowed: false, retryAfterMs: Math.max(100, active[0] + windowMs - now) };
  }
  return { allowed: true, retryAfterMs: 0 };
}

function recordTimestamp(map: Map<string, number[]>, key: string, now: number, windowMs: number): void {
  const existing = map.get(key) ?? [];
  const cutoff = now - windowMs;
  const active = existing.filter((ts) => ts > cutoff);
  active.push(now);
  map.set(key, active);
}

export async function sha256Hex(input: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(input));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0')).join('');
}

export class MessageRateLimiter {
  private readonly userWindows = new Map<string, number[]>();
  private readonly deviceWindows = new Map<string, number[]>();
  private readonly chatBurstWindows = new Map<string, number[]>();
  private readonly duplicateWindows = new Map<string, number[]>();
  private lastSweep = 0;

  private sweep(now: number): void {
    if (now - this.lastSweep < SWEEP_INTERVAL_MS) return;
    this.lastSweep = now;
    const sweepMap = (map: Map<string, number[]>, maxWindow: number) => {
      const cutoff = now - maxWindow;
      for (const [k, list] of map) {
        const active = list.filter((ts) => ts > cutoff);
        if (active.length === 0) map.delete(k);
        else map.set(k, active);
      }
    };
    sweepMap(this.userWindows, SURGE_60S_WINDOW_MS);
    sweepMap(this.deviceWindows, SURGE_60S_WINDOW_MS);
    sweepMap(this.chatBurstWindows, CHAT_BURST_WINDOW_MS);
    sweepMap(this.duplicateWindows, DUPLICATE_WINDOW_MS);
  }

  async checkAndConsume(params: {
    userId: string;
    chatId: string;
    ciphertext: string;
    deviceRateLimitHash?: string | null;
    now?: number;
  }): Promise<MessageRateLimitResult> {
    const now = params.now ?? Date.now();
    this.sweep(now);

    const user10 = peekCheck(this.userWindows, params.userId, now, SURGE_10S_WINDOW_MS, SURGE_10S_LIMIT);
    if (!user10.allowed) {
      return { allowed: false, retryAfterMs: user10.retryAfterMs, reason: 'user_surge' };
    }
    const user60 = peekCheck(this.userWindows, params.userId, now, SURGE_60S_WINDOW_MS, SURGE_60S_LIMIT);
    if (!user60.allowed) {
      return { allowed: false, retryAfterMs: user60.retryAfterMs, reason: 'user_surge' };
    }

    const deviceKey = params.deviceRateLimitHash?.trim();
    if (deviceKey) {
      const dev10 = peekCheck(this.deviceWindows, deviceKey, now, SURGE_10S_WINDOW_MS, SURGE_10S_LIMIT);
      if (!dev10.allowed) {
        return { allowed: false, retryAfterMs: dev10.retryAfterMs, reason: 'device_surge' };
      }
      const dev60 = peekCheck(this.deviceWindows, deviceKey, now, SURGE_60S_WINDOW_MS, SURGE_60S_LIMIT);
      if (!dev60.allowed) {
        return { allowed: false, retryAfterMs: dev60.retryAfterMs, reason: 'device_surge' };
      }
    }

    const chatSenderKey = `${params.chatId}:${params.userId}`;
    const chatBurst = peekCheck(
      this.chatBurstWindows,
      chatSenderKey,
      now,
      CHAT_BURST_WINDOW_MS,
      CHAT_BURST_LIMIT,
    );
    if (!chatBurst.allowed) {
      return { allowed: false, retryAfterMs: chatBurst.retryAfterMs, reason: 'chat_burst' };
    }

    const payloadHash = await sha256Hex(params.ciphertext);
    const dupKey = `${chatSenderKey}:${payloadHash}`;
    const dup = peekCheck(this.duplicateWindows, dupKey, now, DUPLICATE_WINDOW_MS, DUPLICATE_LIMIT);
    if (!dup.allowed) {
      return { allowed: false, retryAfterMs: dup.retryAfterMs, reason: 'duplicate_payload' };
    }

    recordTimestamp(this.userWindows, params.userId, now, SURGE_60S_WINDOW_MS);
    if (deviceKey) {
      recordTimestamp(this.deviceWindows, deviceKey, now, SURGE_60S_WINDOW_MS);
    }
    recordTimestamp(this.chatBurstWindows, chatSenderKey, now, CHAT_BURST_WINDOW_MS);
    recordTimestamp(this.duplicateWindows, dupKey, now, DUPLICATE_WINDOW_MS);

    return { allowed: true };
  }
}

export const workerMessageRateLimiter = new MessageRateLimiter();
export { pruneAndCheck };
