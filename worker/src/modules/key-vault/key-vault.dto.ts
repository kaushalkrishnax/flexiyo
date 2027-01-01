import { z } from 'zod';

const BASE64URL_SALT_RE = /^[A-Za-z0-9_-]{22,44}$/;

export const wrappedKeyScopeSchema = z.enum([
  'chat_epoch',
  'group_epoch',
  'flick',
  'media',
  'private_feed',
]);
export const vaultOtpPurposeSchema = z.enum([
  'change',
  'recover',
  'reset',
  'toggle_recovery',
  'delete',
  'key_vault',
]);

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
  identityPublicKey: z.string().min(1).max(128).optional(),
  privateKeyEnvelope: z.string().min(1).max(8192).optional(),
});

export const upsertWrappedKeysSchema = z.object({
  keys: z.array(wrappedKeyItemSchema).min(1).max(200),
});

export const identityKeySchema = z.object({
  vaultId: z.string().min(1).max(128),
  identityPublicKey: z.string().min(1).max(128),
  privateKeyEnvelope: z.string().min(1).max(8192),
});

export const changePassphraseSchema = z.object({
  vaultId: z.string().min(1).max(128).optional(),
  expectedVersion: z.number().int().min(1),
  vaultOtpToken: z.string().min(16).max(256).optional(),
  encryptedMk: z.string().min(1).max(8192),
  salt: z.string().regex(BASE64URL_SALT_RE, 'Salt must be base64url encoded 16 to 32 bytes'),
  kdfAlgo: z.string().min(1).max(64),
  kdfParams: kdfParamsSchema.optional(),
  kdfParamsJson: z.string().min(2).max(2048).optional(),
  cipherAlgo: z.string().min(1).max(64),
});

export const vaultOtpSendSchema = z.object({
  purpose: vaultOtpPurposeSchema,
  emailTarget: z.enum(['primary', 'recovery']).optional(),
});

export const vaultOtpVerifySchema = z.object({
  purpose: vaultOtpPurposeSchema,
  code: z.string().regex(/^\d{6}$/, 'Enter the 6 digit code'),
});

export const prepareRecoverySchema = z.object({
  vaultOtpToken: z.string().min(16).max(256).optional(),
  password: z.string().min(1).max(512).optional(),
  isFreshInit: z.boolean().optional(),
});

export const commitRecoverySchema = z.object({
  pepperTicket: z.string().min(16).max(256),
  vaultOtpToken: z.string().min(16).max(256).optional(),
  password: z.string().min(1).max(512).optional(),
  isFreshInit: z.boolean().optional(),
  recoveryBlob: z.string().min(1).max(8192),
  recoverySalt: z.string().regex(BASE64URL_SALT_RE, 'Salt must be base64url encoded 16 to 32 bytes'),
  recoveryKdfAlgo: z.string().min(1).max(64),
  recoveryKdfParams: kdfParamsSchema.optional(),
  recoveryKdfParamsJson: z.string().min(2).max(2048).optional(),
  recoveryCipherAlgo: z.string().min(1).max(64),
});

export const unlockRecoverySchema = z.object({
  vaultOtpToken: z.string().min(16).max(256),
  password: z.string().min(1).max(512),
});

export const recoverPassphraseSchema = z.object({
  recoveryTicket: z.string().min(16).max(256),
  expectedVersion: z.number().int().min(1),
  encryptedMk: z.string().min(1).max(8192),
  salt: z.string().regex(BASE64URL_SALT_RE, 'Salt must be base64url encoded 16 to 32 bytes'),
  kdfAlgo: z.string().min(1).max(64),
  kdfParams: kdfParamsSchema.optional(),
  kdfParamsJson: z.string().min(2).max(2048).optional(),
  cipherAlgo: z.string().min(1).max(64),
});

export const disableRecoverySchema = z.object({
  vaultOtpToken: z.string().min(16).max(256),
  acknowledgedStrictE2ee: z.literal(true),
});

export const resetVaultSchema = z.object({
  vaultOtpToken: z.string().min(16).max(256).optional(),
  acknowledgedDataLoss: z.literal(true).optional(),
  encryptedMk: z.string().min(1).max(8192),
  salt: z.string().regex(BASE64URL_SALT_RE, 'Salt must be base64url encoded 16 to 32 bytes'),
  kdfAlgo: z.string().min(1).max(64),
  kdfParams: kdfParamsSchema.optional(),
  kdfParamsJson: z.string().min(2).max(2048).optional(),
  cipherAlgo: z.string().min(1).max(64),
  identityPublicKey: z.string().min(1).max(128),
  privateKeyEnvelope: z.string().min(1).max(8192),
});

export type InitializeVaultInput = z.infer<typeof initializeVaultSchema>;
export type WrappedKeyItemInput = z.infer<typeof wrappedKeyItemSchema>;
export type ChangePassphraseInput = z.infer<typeof changePassphraseSchema>;
export type PrepareRecoveryInput = z.infer<typeof prepareRecoverySchema>;
export type CommitRecoveryInput = z.infer<typeof commitRecoverySchema>;
export type UnlockRecoveryInput = z.infer<typeof unlockRecoverySchema>;
export type RecoverPassphraseInput = z.infer<typeof recoverPassphraseSchema>;
export type DisableRecoveryInput = z.infer<typeof disableRecoverySchema>;
export type ResetVaultInput = z.infer<typeof resetVaultSchema>;
