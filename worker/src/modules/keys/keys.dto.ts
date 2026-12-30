import { z } from 'zod';
import { validateKeyEnvelope } from './keys.validation.js';

export const keyEnvelopeSchema = z.object({
  recipientDeviceId: z.number().int().positive(),
  ephemeralPublicKey: z.string().min(1).max(128),
  nonce: z.string().min(1).max(128),
  ciphertext: z.string().min(1).max(64 * 1024),
  mac: z.string().min(1).max(128),
  vaultId: z.string().min(1).max(128).nullable().optional(),
});

export const publishEpochSchema = z.object({
  epoch: z.number().int().positive(),
  vaultId: z.string().min(1).max(128).nullable().optional(),
  envelopes: z.array(keyEnvelopeSchema).min(1).max(50),
});

export const addEnvelopesSchema = z.object({
  epoch: z.number().int().positive(),
  vaultId: z.string().min(1).max(128).nullable().optional(),
  envelopes: z.array(keyEnvelopeSchema).min(1).max(50),
});

export const batchEnvelopesSchema = z.object({
  items: z
    .array(
      z.object({
        chatId: z.string().min(1).max(128),
        epoch: z.number().int().positive().nullable().optional(),
      }),
    )
    .min(1)
    .max(50),
});

export type KeyEnvelopeInput = z.infer<typeof keyEnvelopeSchema>;

export function parseEnvelopeList(
  envelopes: KeyEnvelopeInput[],
): { ok: true; rows: KeyEnvelopeInput[] } | { ok: false; error: string } {
  const seen = new Set<number>();
  for (const envelope of envelopes) {
    if (seen.has(envelope.recipientDeviceId)) {
      return { ok: false, error: 'duplicate_recipient_device' };
    }
    seen.add(envelope.recipientDeviceId);
    const invalid = validateKeyEnvelope(envelope as unknown as Record<string, unknown>);
    if (invalid) return { ok: false, error: invalid };
  }
  return { ok: true, rows: envelopes };
}
