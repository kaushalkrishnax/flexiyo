import { z } from 'zod';

const BASE64URL_SALT_RE = /^[A-Za-z0-9_-]{22,44}$/;

export const wrappedKeyScopeSchema = z.enum(['chat_epoch', 'flick', 'media', 'private_feed']);

export const kdfParamsSchema = z.union([
  z.record(z.string(), z.unknown()),
  z.string().min(2).max(2048),
]);

export const wrappedKeyItemSchema = z.object({
  scopeType: wrappedKeyScopeSchema,
  scopeId: z.string().min(1).max(200),
  epoch: z.number().int().min(0).default(0),
  wrappedKey: z.string().min(1).max(8192),
  cipherAlgo: z.string().min(1).max(64),
});

export const initializeVaultSchema = z.object({
  encryptedMk: z.string().min(1).max(8192),
  salt: z.string().regex(BASE64URL_SALT_RE, 'Salt must be base64url encoded 16 to 32 bytes'),
  kdfAlgo: z.string().min(1).max(64),
  kdfParams: kdfParamsSchema.optional(),
  kdfParamsJson: z.string().min(2).max(2048).optional(),
  cipherAlgo: z.string().min(1).max(64),
  wrappedKeys: z.array(wrappedKeyItemSchema).max(500).optional(),
});

export const upsertWrappedKeysSchema = z.object({
  keys: z.array(wrappedKeyItemSchema).min(1).max(200),
});

export const changePassphraseSchema = z.object({
  expectedVersion: z.number().int().min(1),
  encryptedMk: z.string().min(1).max(8192),
  salt: z.string().regex(BASE64URL_SALT_RE, 'Salt must be base64url encoded 16 to 32 bytes'),
  kdfAlgo: z.string().min(1).max(64),
  kdfParams: kdfParamsSchema.optional(),
  kdfParamsJson: z.string().min(2).max(2048).optional(),
  cipherAlgo: z.string().min(1).max(64),
});

export type InitializeVaultInput = z.infer<typeof initializeVaultSchema>;
export type WrappedKeyItemInput = z.infer<typeof wrappedKeyItemSchema>;
export type ChangePassphraseInput = z.infer<typeof changePassphraseSchema>;
