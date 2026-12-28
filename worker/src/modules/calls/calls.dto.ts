import { z } from 'zod';
import { CALL_EVENTS, type CallEvent, type CallType } from './calls.types.js';

export const callNotifySchema = z.object({
  chatId: z.string().min(1).max(128),
  callId: z.string().uuid('callId must be a valid UUID'),
  event: z.enum(CALL_EVENTS),
  callType: z.enum(['voice', 'video']).optional(),
  reason: z.string().max(80).optional(),
  sdp: z.string().max(65536).optional(),
  sdpType: z.string().max(32).optional(),
});

export interface NotifyCallInput {
  userId: string;
  profileId: string;
  chatId: string;
  callId: string;
  event: CallEvent;
  callType?: CallType;
  reason?: string;
  sdp?: string;
  sdpType?: string;
}

export interface NotifyCallOutputDto {
  ok: true;
  callId: string;
  chatId: string;
  event: CallEvent;
  ts: number;
}
