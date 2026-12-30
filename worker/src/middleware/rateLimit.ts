import { createSqlDatabase } from '../core/db.js';
import { LimitsTursoRepository } from '../modules/limits/limits.turso.repository.js';
import type { Env } from '../types.js';

interface RateLimitEntry {
  count: number;
  windowStart: number;
}

const store = new Map<string, RateLimitEntry>();

const STORE_MAX_AGE_MS = 60 * 60 * 1000;
let lastSweep = 0;

export interface RateLimitOptions {
  limit?: number;
  windowMs?: number;
}

function clientIp(request: Request): string {
  return (
    request.headers.get('CF-Connecting-IP') ||
    request.headers.get('X-Forwarded-For')?.split(',')[0]?.trim() ||
    'unknown'
  );
}

function sweepExpired(now: number): void {
  if (now - lastSweep < 60_000) return;
  lastSweep = now;
  for (const [key, entry] of store) {
    if (now - entry.windowStart > STORE_MAX_AGE_MS) store.delete(key);
  }
}

export function checkRateLimit(
  identifier: string,
  options: RateLimitOptions = {},
): boolean {
  const limit = options.limit ?? 20;
  const windowMs = options.windowMs ?? 60_000;
  const now = Date.now();

  sweepExpired(now);

  const entry = store.get(identifier);

  if (!entry || now - entry.windowStart > windowMs) {
    store.set(identifier, { count: 1, windowStart: now });
    return true;
  }

  if (entry.count >= limit) {
    return false;
  }

  entry.count++;
  return true;
}

export function rateLimitMiddleware(
  options: RateLimitOptions = {},
): (request: Request) => Response | undefined {
  return (request: Request): Response | undefined => {
    const url = new URL(request.url);
    const identifier = `${request.method}:${url.pathname}:${clientIp(request)}`;

    const allowed = checkRateLimit(identifier, options);
    if (!allowed) {
      return new Response(
        JSON.stringify({ error: 'Too many requests. Please slow down.' }),
        {
          status: 429,
          headers: {
            'Content-Type': 'application/json',
            'Retry-After': String(Math.ceil((options.windowMs ?? 60_000) / 1000)),
          },
        },
      );
    }
    return undefined;
  };
}

export async function checkRateLimitDistributed(
  env: Env,
  identifier: string,
  options: RateLimitOptions = {},
): Promise<boolean> {
  const db = createSqlDatabase(env);
  const limitsRepo = new LimitsTursoRepository(db);
  const limit = options.limit ?? 20;
  const windowMs = options.windowMs ?? 60_000;
  const windowStart = Math.floor(Date.now() / windowMs) * windowMs;
  const nowSec = Math.floor(Date.now() / 1000);
  return (
    (await limitsRepo.reserve('rate_limit', identifier, String(windowStart), 1, limit, nowSec)) !=
    null
  );
}
