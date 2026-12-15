import { IRequest, Router } from 'itty-router';
import { authMiddleware } from '../middleware/auth.js';
import { getSqlDb } from '../database/turso.js';
import {
  emailVerificationRequiredResponse,
  isEmailVerified,
} from '../services/userVerification.js';
import { addLimitUsage, getLimitUsed, utcDayString } from '../services/limits.js';
import type { AuthenticatedRequest, Env } from '../types.js';
import { generateId } from '../utils/crypto.js';
import { isPng, resizePngIfNeeded } from '../utils/pngResize.js';

export const stickersRouter = Router({ base: '/api' });

const DEFAULT_AI_NEURONS_PER_DAY = 100;
const MAX_UPLOAD_BYTES = 5 * 1024 * 1024;
const PRIMARY_VISION_MODEL = '@cf/meta/llama-4-scout-17b-16e-instruct';
const FALLBACK_VISION_MODEL = '@cf/mistralai/mistral-small-3.1-24b-instruct';
const AI_TIMEOUT_MS = 12_000;

// Cloudflare Workers AI published rates (neurons per 1M tokens).
const MODEL_NEURON_RATES: Record<string, { inputPerM: number; outputPerM: number }> = {
  [PRIMARY_VISION_MODEL]: { inputPerM: 24_454, outputPerM: 77_273 },
  [FALLBACK_VISION_MODEL]: { inputPerM: 31_876, outputPerM: 50_488 },
};

interface ModerationResult {
  safe: boolean;
  reason: string;
  title: string;
  neurons: number;
}

function jsonResponse(body: unknown, status = 200, extraHeaders?: Record<string, string>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', ...extraHeaders },
  });
}

function dailyNeuronLimit(env: Env): number {
  const raw = env.USER_WORKERS_AI_PER_DAY_LIMIT;
  if (raw == null) return DEFAULT_AI_NEURONS_PER_DAY;
  const parsed = parseInt(raw, 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : DEFAULT_AI_NEURONS_PER_DAY;
}

function toBase64(bytes: Uint8Array): string {
  let binary = '';
  const chunkSize = 0x8000;
  for (let i = 0; i < bytes.length; i += chunkSize) {
    binary += String.fromCharCode(...bytes.subarray(i, i + chunkSize));
  }
  return btoa(binary);
}

function clampTitleWords(raw: string, maxWords = 30): string {
  const words = raw.trim().split(/\s+/).filter(Boolean);
  if (words.length === 0) return 'Custom sticker cutout';
  return words.slice(0, maxWords).join(' ');
}

function computeNeurons(model: string, raw: unknown): number {
  const rates = MODEL_NEURON_RATES[model] ?? { inputPerM: 24_454, outputPerM: 77_273 };
  if (raw && typeof raw === 'object') {
    const usage = (raw as Record<string, unknown>).usage as
      | Record<string, unknown>
      | undefined;
    if (usage && typeof usage === 'object') {
      const promptTokens = Number(usage.prompt_tokens ?? 0);
      const completionTokens = Number(usage.completion_tokens ?? 0);
      if (promptTokens > 0 || completionTokens > 0) {
        const exact =
          (promptTokens * rates.inputPerM + completionTokens * rates.outputPerM) /
          1_000_000;
        return Math.max(1, Math.ceil(exact));
      }
      const totalTokens = Number(usage.total_tokens ?? 0);
      if (totalTokens > 0) {
        return Math.max(1, Math.ceil((totalTokens * rates.inputPerM) / 1_000_000));
      }
    }
  }
  return 1;
}

function parseAiJson(raw: unknown, model: string): ModerationResult {
  const neurons = computeNeurons(model, raw);
  let text = '';
  if (typeof raw === 'string') {
    text = raw;
  } else if (raw && typeof raw === 'object') {
    const obj = raw as Record<string, unknown>;
    if (typeof obj.safe === 'boolean') {
      return {
        safe: obj.safe,
        reason: typeof obj.reason === 'string' ? obj.reason : '',
        title: clampTitleWords(
          typeof obj.title === 'string' ? obj.title : 'Custom sticker cutout',
        ),
        neurons,
      };
    }
    if (typeof obj.response === 'string') {
      text = obj.response;
    } else if (Array.isArray(obj.choices) && obj.choices.length > 0) {
      const first = obj.choices[0] as Record<string, unknown>;
      const msg = first.message as Record<string, unknown> | undefined;
      if (typeof msg?.content === 'string') text = msg.content;
    }
  }

  const cleaned = text
    .trim()
    .replace(/^```(?:json)?\s*/i, '')
    .replace(/\s*```$/i, '')
    .trim();
  const parsed = JSON.parse(cleaned) as Partial<ModerationResult>;
  if (typeof parsed.safe !== 'boolean') {
    throw new Error('Missing boolean safe field in AI response');
  }
  return {
    safe: parsed.safe,
    reason: typeof parsed.reason === 'string' ? parsed.reason : '',
    title: clampTitleWords(
      typeof parsed.title === 'string' ? parsed.title : 'Custom sticker cutout',
    ),
    neurons,
  };
}

async function runSinglePassModeration(
  ai: Ai,
  pngBytes: Uint8Array,
): Promise<ModerationResult> {
  const dataUri = `data:image/png;base64,${toBase64(pngBytes)}`;
  const prompt = [
    'Analyze this transparent sticker cutout image and respond ONLY with strict JSON matching:',
    '{ "safe": boolean, "reason": string, "title": string }',
    'Rules:',
    '1. Set "safe": false if the sticker contains nudity/NSFW, gore/violence, hate symbols, harassment, or illegal content.',
    '2. Set "title" to a concise, factual visual description (strictly <= 30 words) covering the subject, expression/action, and any visible text inside the sticker.',
  ].join('\n');

  const callModel = async (model: string): Promise<ModerationResult> => {
    const runPromise = (ai.run as (m: string, input: unknown) => Promise<unknown>)(
      model,
      {
        messages: [
          {
            role: 'user',
            content: [
              { type: 'text', text: prompt },
              { type: 'image_url', image_url: { url: dataUri } },
            ],
          },
        ],
        max_tokens: 120,
        temperature: 0.1,
      },
    );
    const timeoutPromise = new Promise<never>((_, reject) =>
      setTimeout(() => reject(new Error('AI_TIMEOUT')), AI_TIMEOUT_MS),
    );
    const result = await Promise.race([runPromise, timeoutPromise]);
    return parseAiJson(result, model);
  };

  try {
    return await callModel(PRIMARY_VISION_MODEL);
  } catch {
    return await callModel(FALLBACK_VISION_MODEL);
  }
}

async function extractUploadedPng(request: Request): Promise<Uint8Array | null> {
  const ct = request.headers.get('content-type') ?? '';
  if (ct.includes('multipart/form-data')) {
    const form = await request.formData();
    const file = form.get('file');
    if (file && typeof file === 'object' && 'arrayBuffer' in file) {
      const buf = await (file as Blob).arrayBuffer();
      return buf.byteLength <= MAX_UPLOAD_BYTES ? new Uint8Array(buf) : null;
    }
    return null;
  }

  const lenHeader = request.headers.get('content-length');
  if (lenHeader != null && Number(lenHeader) > MAX_UPLOAD_BYTES) return null;
  const buf = await request.arrayBuffer();
  if (buf.byteLength === 0 || buf.byteLength > MAX_UPLOAD_BYTES) return null;
  return new Uint8Array(buf);
}

stickersRouter.post('/stickers/cutouts', authMiddleware, async (request: IRequest, env: Env) => {
  const authed = request as unknown as AuthenticatedRequest;
  const userId = authed.user.sub;
  const db = getSqlDb(env, request);

  const day = utcDayString();
  const [verified, usedBefore] = await Promise.all([
    isEmailVerified(db, userId),
    getLimitUsed(db, 'ai_neurons', userId, day),
  ]);
  if (!verified) {
    return emailVerificationRequiredResponse('sticker cutouts');
  }

  const rawBytes = await extractUploadedPng(request);
  if (!rawBytes || !isPng(rawBytes)) {
    return jsonResponse({ error: 'Valid PNG file (<= 5 MB) is required' }, 400);
  }

  let resizedPng: Uint8Array;
  try {
    resizedPng = await resizePngIfNeeded(rawBytes, 512);
  } catch (err) {
    return jsonResponse(
      { error: err instanceof Error ? err.message : 'Invalid PNG image' },
      400,
    );
  }

  if (!env.AI) {
    return jsonResponse({ error: 'Workers AI binding is not configured' }, 503);
  }

  const neuronCap = dailyNeuronLimit(env);
  if (usedBefore >= neuronCap) {
    return jsonResponse(
      { error: `Daily AI limit reached (${neuronCap} neurons/day). Come back tomorrow!` },
      429,
    );
  }

  // Step 3: Single pass safety & < is 30 word title generation via Workers AI
  let moderation: ModerationResult;
  try {
    moderation = await runSinglePassModeration(env.AI, resizedPng);
  } catch (err) {
    console.error('Workers AI sticker moderation failed', err);
    return jsonResponse(
      { error: 'Sticker safety check unavailable; please try again' },
      502,
    );
  }

  const neuronsUsedToday = await addLimitUsage(
    db,
    'ai_neurons',
    userId,
    day,
    moderation.neurons,
  );

  if (!moderation.safe) {
    return jsonResponse(
      { error: moderation.reason || 'Sticker rejected by safety check' },
      400,
    );
  }

  const id = generateId();
  const r2Key = `stickers/${userId}/${id}.png`;
  const url = new URL(request.url);
  const cutoutUrl = `${url.origin}/api/stickers/cutouts/${id}`;
  const createdAt = Math.floor(Date.now() / 1000);

  await Promise.all([
    env.MEDIA.put(r2Key, resizedPng, {
      httpMetadata: { contentType: 'image/png' },
    }),
    db
      .prepare(
        `INSERT INTO sticker_cutouts (id, creator_id, title, cutout_url, created_at)
         VALUES (?, ?, ?, ?, ?)`,
      )
      .bind(id, userId, moderation.title, cutoutUrl, createdAt)
      .run(),
  ]);

  return jsonResponse(
    {
      id,
      creator_id: userId,
      title: moderation.title,
      cutout_url: cutoutUrl,
      created_at: createdAt,
      neurons_charged: moderation.neurons,
      neurons_used_today: neuronsUsedToday,
      neurons_limit_today: neuronCap,
    },
    201,
  );
});

stickersRouter.get('/stickers/cutouts', authMiddleware, async (request: IRequest, env: Env) => {
  const authed = request as unknown as AuthenticatedRequest;
  const db = getSqlDb(env, request);
  const url = new URL(request.url);
  const rawIds = url.searchParams.get('ids');

  if (rawIds != null) {
    const ids = Array.from(
      new Set(
        rawIds
          .split(',')
          .map((s) => s.trim())
          .filter(Boolean)
          .slice(0, 30),
      ),
    );
    if (ids.length === 0) {
      return jsonResponse({ cutouts: [] });
    }
    const placeholders = ids.map(() => '?').join(', ');
    const { results } = await db
      .prepare(
        `SELECT id, creator_id, title, cutout_url, created_at
         FROM sticker_cutouts
         WHERE id IN (${placeholders})`,
      )
      .bind(...ids)
      .all<{
        id: string;
        creator_id: string;
        title: string;
        cutout_url: string;
        created_at: number;
      }>();

    const byId = new Map((results ?? []).map((r) => [r.id, r]));
    const ordered = ids
      .map((id) => byId.get(id))
      .filter((r): r is NonNullable<typeof r> => r != null);
    return jsonResponse(
      { cutouts: ordered },
      200,
      { 'Cache-Control': 'public, max-age=30, stale-while-revalidate=60' },
    );
  }

  const { results } = await db
    .prepare(
      `SELECT id, creator_id, title, cutout_url, created_at
       FROM sticker_cutouts
       WHERE creator_id = ?
       ORDER BY created_at DESC
       LIMIT 50`,
    )
    .bind(authed.user.sub)
    .all();

  return jsonResponse({ cutouts: results ?? [] });
});

stickersRouter.get('/stickers/cutouts/:id', async (request: IRequest, env: Env, ctx: ExecutionContext) => {
  const id = request.params?.id;
  if (!id) return jsonResponse({ error: 'Missing sticker id' }, 400);

  const cache = (caches as unknown as { default: Cache }).default;
  const cacheKey = new Request(request.url, { method: 'GET' });
  const ifNoneMatch = request.headers.get('If-None-Match');
  const cached = await cache.match(cacheKey);
  if (cached) {
    const cachedEtag = cached.headers.get('ETag');
    if (ifNoneMatch && cachedEtag && ifNoneMatch === cachedEtag) {
      return new Response(null, {
        status: 304,
        headers: {
          ETag: cachedEtag,
          'Cache-Control': 'public, max-age=31536000, immutable',
        },
      });
    }
    return cached;
  }

  const db = getSqlDb(env, request);
  const row = await db
    .prepare('SELECT creator_id FROM sticker_cutouts WHERE id = ?')
    .bind(id)
    .first<{ creator_id: string }>();
  if (!row) return jsonResponse({ error: 'Sticker not found' }, 404);

  const obj = await env.MEDIA.get(
    `stickers/${row.creator_id}/${id}.png`,
    ifNoneMatch ? { onlyIf: { etagDoesNotMatch: ifNoneMatch } } : undefined,
  );
  if (!obj) return jsonResponse({ error: 'Sticker asset missing' }, 404);

  const etag = obj.httpEtag;
  const cacheControl = 'public, max-age=31536000, immutable';
  if (!('body' in obj) || !obj.body) {
    return new Response(null, {
      status: 304,
      headers: {
        ETag: etag,
        'Cache-Control': cacheControl,
      },
    });
  }

  const response = new Response(obj.body, {
    status: 200,
    headers: {
      'Content-Type': obj.httpMetadata?.contentType ?? 'image/png',
      'Content-Length': String(obj.size),
      ETag: etag,
      'Cache-Control': cacheControl,
    },
  });
  ctx.waitUntil(cache.put(cacheKey, response.clone()));
  return response;
});
