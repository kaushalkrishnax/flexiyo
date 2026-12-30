import { z } from 'zod';

const MAX_CIPHERTEXT_CHARS = 64 * 1024;
export const MESSAGE_EFFECT_IDS = ['hearts', 'fire', 'water', 'pet_fur', 'sparkle'] as const;

export const chatKeyMessageSchema = z.object({
  encryptionVersion: z.literal(2),
  id: z.string().uuid('Message ID must be a UUID'),
  ciphertext: z.string().min(1).max(MAX_CIPHERTEXT_CHARS),
  nonce: z.string().min(1).max(128),
  authTag: z.string().min(1).max(128),
  keyEpoch: z.number().int().positive(),
  recipientId: z.string().uuid('recipientId must be a valid UUID'),
  mediaId: z.string().uuid('mediaId must be a valid UUID').nullable().optional(),
  mediaIds: z.array(z.string().uuid('mediaId must be a valid UUID')).max(10).nullable().optional(),
  replyToId: z.string().uuid().nullable().optional(),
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
  messageIds: z.array(z.string().uuid()).min(1).max(100),
});

export const reactionSchema = z.object({
  emoji: z.string().min(1).max(10),
});

export type ChatKeyMessageInput = z.infer<typeof chatKeyMessageSchema>;
export type ChatKeyEditInput = z.infer<typeof chatKeyEditSchema>;
