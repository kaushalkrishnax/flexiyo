import { z } from 'zod';

export const createPairingSessionSchema = z.object({
  initiatorEphemeralPublic: z.string().min(1).max(128),
});

export const joinPairingSessionSchema = z.object({
  installationId: z.string().min(1).max(128),
  identityPublicKey: z.string().min(1).max(128),
  joinedEphemeralPublic: z.string().min(1).max(128),
  nonce: z.string().min(1).max(128),
  ciphertext: z.string().min(1).max(4096),
  mac: z.string().min(1).max(128),
});

export const initPairingTokenSchema = z.object({
  encryptedKeyBundle: z.string().min(1).max(8192),
});

export const claimPairingTokenSchema = z
  .object({
    pairingId: z.string().min(1).max(128).optional(),
    manualCode: z.string().min(4).max(32).optional(),
    installationId: z.string().min(1).max(128),
    identityPublicKey: z.string().min(1).max(128),
    sessionDeviceHash: z.string().min(1).max(128),
  })
  .refine((d) => Boolean(d.pairingId || d.manualCode), {
    message: 'pairingId or manualCode is required',
  });

export const companionInitSchema = z.object({
  installationId: z.string().min(1).max(128),
  identityPublicKey: z.string().min(1).max(128),
  ephemeralPublicKey: z.string().min(1).max(128),
  deviceName: z.string().max(120).optional(),
  platform: z.enum(['android', 'ios', 'web', 'desktop']).optional(),
});

export const companionApproveSchema = z.object({
  approverEphemeralPublic: z.string().min(1).max(128),
  encryptedSessionNonce: z.string().min(1).max(128),
  encryptedSessionCiphertext: z.string().min(1).max(8192),
  encryptedSessionMac: z.string().min(1).max(128),
  companionIdentityPublicKey: z.string().min(1).max(128).optional(),
});
