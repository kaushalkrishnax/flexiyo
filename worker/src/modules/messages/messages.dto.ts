import { z } from 'zod';
import { isValidIdOrShortId } from '../../core/base62.js';

const MAX_CIPHERTEXT_CHARS = 64 * 1024;
export const MESSAGE_EFFECT_IDS = ['hearts', 'fire', 'water', 'pet_fur', 'sparkle'] as const;

const idSchema = (label: string) =>
  z
    .string()
    .min(1)
    .max(64)
    .refine((val) => isValidIdOrShortId(val), {
      message: `${label} must be a valid UUID or Base62 short ID`,
    });

export const chatKeyMessageSchema = z.object({
  encryptionVersion: z.literal(2),
  id: idSchema('Message ID'),
  ciphertext: z.string().min(1).max(MAX_CIPHERTEXT_CHARS),
  nonce: z.string().min(1).max(128),
  authTag: z.string().min(1).max(128),
  keyEpoch: z.number().int().positive(),
  recipientId: idSchema('recipientId'),
  mediaId: idSchema('mediaId').nullable().optional(),
  mediaIds: z.array(idSchema('mediaId')).max(10).nullable().optional(),
  replyToId: idSchema('replyToId').nullable().optional(),
  effectId: z.enum(MESSAGE_EFFECT_IDS).nullable().optional(),
  messageType: z.enum(['signal', 'gif', 'sticker', 'music']).optional(),
  isForwarded: z.boolean().optional(),
});

export const chatKeyEditSchema = z.object({
  encryptionVersion: z.literal(2),
  ciphertext: z.string().min(1).max(MAX_CIPHERTEXT_CHARS),
  nonce: z.string().min(1).max(128),
  authTag: z.string().min(1).max(128),
  keyEpoch: z.number().int().positive(),
  version: z.number().int().positive(),
});

export const deleteForMeSchema = z.object({
  messageIds: z.array(idSchema('messageId')).min(1).max(100),
});

export const reactionSchema = z.object({
  emoji: z.string().min(1).max(10),
});

export type ChatKeyMessageInput = z.infer<typeof chatKeyMessageSchema>;
export type ChatKeyEditInput = z.infer<typeof chatKeyEditSchema>;
