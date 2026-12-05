import { IRequest, Router } from 'itty-router';
import { authMiddleware } from '../middleware/auth.js';
import { getSqlDb } from '../database/turso.js';
import {
  emailVerificationRequiredResponse,
  isEmailVerified,
} from '../services/userVerification.js';
import type { AuthenticatedRequest, Env } from '../types.js';
import { generateId } from '../utils/crypto.js';
import { isPng, resizePngIfNeeded } from '../utils/pngResize.js';

export const stickersRouter = Router({ base: '/api' });

const DAILY_CUTOUT_LIMIT = 5;
const MAX_UPLOAD_BYTES = 5 * 1024 * 1024;
const PRIMARY_VISION_MODEL = '@cf/meta/llama-4-scout-17b-16e-instruct';
const FALLBACK_VISION_MODEL = '@cf/mistralai/mistral-small-3.1-24b-instruct';
const AI_TIMEOUT_MS = 12_000;

interface ModerationResult {
  safe: boolean;
  reason: string;
  title: string;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

function utcDayStartUnixSec(now = new Date()): number {
  return Math.floor(
    Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()) / 1000,
  );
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

function parseAiJson(raw: unknown): ModerationResult {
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
    return parseAiJson(result);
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

  if (!(await isEmailVerified(db, userId))) {
    return emailVerificationRequiredResponse('sticker cutouts');
  }

  // Step 1: Per-user daily quota enforcement (5 cutouts/UTC day)
  const dayStart = utcDayStartUnixSec();
  const countRow = await db
    .prepare(
      'SELECT COUNT(*) AS cnt FROM sticker_cutouts WHERE creator_id = ? AND created_at >= ?',
    )
    .bind(userId, dayStart)
    .first<{ cnt: number | string }>();
  const usedToday = Number(countRow?.cnt ?? 0);
  if (usedToday >= DAILY_CUTOUT_LIMIT) {
    return jsonResponse(
      { error: 'Daily sticker limit reached (5/day). Come back tomorrow!' },
      429,
    );
  }

  // Step 2: Validate & aspect-preserving resize to <= 512 px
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

  // Step 3: Single-pass safety & <=30-word title generation via Workers AI
  if (!env.AI) {
    return jsonResponse({ error: 'Workers AI binding is not configured' }, 503);
  }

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

  if (!moderation.safe) {
    return jsonResponse(
      { error: moderation.reason || 'Sticker rejected by safety check' },
      400,
    );
  }

  // Step 4: Store resized PNG in R2 and persist metadata in Turso
  const id = generateId();
  const r2Key = `stickers/${userId}/${id}.png`;
  await env.MEDIA.put(r2Key, resizedPng, {
    httpMetadata: { contentType: 'image/png' },
  });

  const url = new URL(request.url);
  const cutoutUrl = `${url.origin}/api/stickers/cutouts/${id}`;
  const createdAt = Math.floor(Date.now() / 1000);

  await db
    .prepare(
      `INSERT INTO sticker_cutouts (id, creator_id, title, cutout_url, created_at)
       VALUES (?, ?, ?, ?, ?)`,
    )
    .bind(id, userId, moderation.title, cutoutUrl, createdAt)
    .run();

  return jsonResponse(
    {
      id,
      creator_id: userId,
      title: moderation.title,
      cutout_url: cutoutUrl,
      created_at: createdAt,
      remaining_today: Math.max(0, DAILY_CUTOUT_LIMIT - (usedToday + 1)),
    },
    201,
  );
});

stickersRouter.get('/stickers/cutouts', authMiddleware, async (request: IRequest, env: Env) => {
  const authed = request as unknown as AuthenticatedRequest;
  const db = getSqlDb(env, request);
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

  return jsonResponse({ cutouts: results });
});

stickersRouter.get('/stickers/cutouts/:id', async (request: IRequest, env: Env) => {
  const id = request.params?.id;
  if (!id) return jsonResponse({ error: 'Missing sticker id' }, 400);
  const db = getSqlDb(env, request);
  const row = await db
    .prepare('SELECT creator_id FROM sticker_cutouts WHERE id = ?')
    .bind(id)
    .first<{ creator_id: string }>();
  if (!row) return jsonResponse({ error: 'Sticker not found' }, 404);

  const obj = await env.MEDIA.get(`stickers/${row.creator_id}/${id}.png`);
  if (!obj) return jsonResponse({ error: 'Sticker asset missing' }, 404);

  return new Response(obj.body, {
    status: 200,
    headers: {
      'Content-Type': 'image/png',
      'Cache-Control': 'public, max-age=31536000, immutable',
    },
  });
});
