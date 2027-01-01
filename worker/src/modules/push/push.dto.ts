import { z } from 'zod';
import type { PushPlatform } from './push.types.js';

export const registerPushTokenSchema = z.object({
  token: z.string().min(1).max(4096),
  platform: z.enum(['android', 'ios', 'web']).optional(),
});

export interface RegisterPushTokenInput {
  userId: string;
  token: string;
  platform?: PushPlatform;
  sessionId: number | null;
}

export interface UnregisterPushTokenInput {
  userId: string;
  token: string;
}

export interface SendMessagePushInput {
  senderProfileId: string;
  recipientProfileId: string;
  chatId: string;
  recipientHasActiveSocket: boolean;
  isGroup?: boolean;
  imageUrl?: string | null;
  messageId?: string;
  ciphertext?: string;
  nonce?: string;
  authTag?: string;
  keyEpoch?: number;
  senderDeviceId?: number;
  createdAt?: number;
}

export interface SendRequestPushInput {
  senderProfileId: string;
  receiverProfileId: string;
  requestId: string;
  requestType: 'follow' | 'message';
}
