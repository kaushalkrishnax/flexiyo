import { z } from 'zod';
import { CALL_EVENTS, type CallEvent, type CallType } from './calls.types.js';

export const callNotifySchema = z.object({
  chatId: z.string().min(1).max(128),
  callId: z.string().uuid('callId must be a valid UUID'),
  event: z.enum(CALL_EVENTS),
  callType: z.enum(['voice', 'video']).optional(),
  isGroupCall: z.boolean().optional(),
  participantCount: z.number().int().min(0).max(8).optional(),
  reason: z.string().max(80).optional(),
  sdp: z.string().max(65536).optional(),
  sdpType: z.string().max(32).optional(),
});

export const callStartSchema = z.object({
  chatId: z.string().min(1).max(128),
  originType: z.enum(['chat', 'group']),
  mode: z.enum(['audio', 'video']),
  callId: z.string().uuid('callId must be a valid UUID').optional(),
});

export const callInviteSchema = z.object({
  inviteeProfileId: z.string().min(1).max(128),
  inviteChatId: z.string().min(1).max(128).optional(),
});

export const callCancelInviteSchema = z.object({
  inviteeProfileId: z.string().min(1).max(128),
  inviteChatId: z.string().min(1).max(128).optional(),
});

export interface NotifyCallInput {
  userId: string;
  profileId: string;
  chatId: string;
  callId: string;
  event: CallEvent;
  callType?: CallType;
  isGroupCall?: boolean;
  participantCount?: number;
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
