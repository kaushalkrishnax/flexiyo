import { addLimitUsage, getLimitUsed, utcDayString } from './limits.js';
import type { SqlDatabase } from '../database/turso.js';
import type { Env } from '../types.js';

export const DEFAULT_AI_NEURONS_PER_DAY = 100;
const PRIMARY_VISION_MODEL = '@cf/meta/llama-4-scout-17b-16e-instruct';
const FALLBACK_VISION_MODEL = '@cf/mistralai/mistral-small-3.1-24b-instruct';
const AI_TIMEOUT_MS = 12_000;

// Cloudflare Workers AI published rates (neurons per 1M tokens).
const MODEL_NEURON_RATES: Record<string, { inputPerM: number; outputPerM: number }> = {
  [PRIMARY_VISION_MODEL]: { inputPerM: 24_454, outputPerM: 77_273 },
  [FALLBACK_VISION_MODEL]: { inputPerM: 31_876, outputPerM: 50_488 },
};

export interface ImageSafetyResult {
  safe: boolean;
  reason: string;
  title: string;
  neurons: number;
}

export function dailyNeuronLimit(env: Env): number {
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
  if (words.length === 0) return 'Image upload';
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

function parseAiJson(raw: unknown, model: string): ImageSafetyResult {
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
        title: clampTitleWords(typeof obj.title === 'string' ? obj.title : 'Image upload'),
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
  const parsed = JSON.parse(cleaned) as Partial<ImageSafetyResult>;
  if (typeof parsed.safe !== 'boolean') {
    throw new Error('Missing boolean safe field in AI response');
  }
  return {
    safe: parsed.safe,
    reason: typeof parsed.reason === 'string' ? parsed.reason : '',
    title: clampTitleWords(typeof parsed.title === 'string' ? parsed.title : 'Image upload'),
    neurons,
  };
}

export async function runImageSafetyCheck(
  ai: Ai,
  bytes: Uint8Array,
  mimeType: 'image/png' | 'image/webp' = 'image/webp',
  contextLabel = 'user-uploaded profile image',
): Promise<ImageSafetyResult> {
  const dataUri = `data:${mimeType};base64,${toBase64(bytes)}`;
  const prompt = [
    `Analyze this ${contextLabel} and respond ONLY with strict JSON matching:`,
    '{ "safe": boolean, "reason": string, "title": string }',
    'Rules:',
    '- safe: false if the image contains nudity/NSFW/sexual content, extreme gore/graphic violence, hate symbols, self-harm, or illegal acts; otherwise true.',
    '- reason: short explanation when safe is false, empty string when safe is true.',
    '- title: concise descriptive title of at most 30 words.',
  ].join('\n');

  const models = [PRIMARY_VISION_MODEL, FALLBACK_VISION_MODEL] as const;
  let lastError: unknown = null;

  for (const model of models) {
    try {
      const runPromise = ai.run(model as Parameters<Ai['run']>[0], {
        messages: [
          {
            role: 'user',
            content: [
              { type: 'text', text: prompt },
              { type: 'image_url', image_url: { url: dataUri } },
            ],
          },
        ],
        max_tokens: 160,
        temperature: 0.1,
      });

      const raw = await Promise.race([
        runPromise,
        new Promise<never>((_, reject) =>
          setTimeout(() => reject(new Error('AI timeout')), AI_TIMEOUT_MS),
        ),
      ]);

      return parseAiJson(raw, model);
    } catch (error) {
      lastError = error;
    }
  }

  throw lastError instanceof Error ? lastError : new Error('AI moderation failed');
}

export async function checkImageSafetyWithBudget(
  env: Env,
  db: SqlDatabase,
  userId: string,
  bytes: Uint8Array,
  mimeType: 'image/png' | 'image/webp',
  contextLabel: string,
): Promise<
  | { ok: true; result: ImageSafetyResult; neuronsUsedToday: number; neuronCap: number }
  | { ok: false; status: number; error: string }
> {
  if (!env.AI) {
    return { ok: false, status: 503, error: 'Image safety service is not configured' };
  }

  const day = utcDayString();
  const neuronCap = dailyNeuronLimit(env);
  const usedBefore = await getLimitUsed(db, 'ai_neurons', userId, day);
  if (usedBefore >= neuronCap) {
    return {
      ok: false,
      status: 429,
      error: `Daily AI limit reached (${neuronCap} neurons/day). Come back tomorrow!`,
    };
  }

  let moderation: ImageSafetyResult;
  try {
    moderation = await runImageSafetyCheck(env.AI, bytes, mimeType, contextLabel);
  } catch (error) {
    console.error('Image safety moderation failed:', error);
    return {
      ok: false,
      status: 503,
      error: 'Image safety check unavailable; please try again',
    };
  }

  const neuronsUsedToday = await addLimitUsage(
    db,
    'ai_neurons',
    userId,
    day,
    moderation.neurons,
  );

  if (!moderation.safe) {
    return {
      ok: false,
      status: 422,
      error: moderation.reason || 'Image rejected by safety check',
    };
  }

  return { ok: true, result: moderation, neuronsUsedToday, neuronCap };
}
