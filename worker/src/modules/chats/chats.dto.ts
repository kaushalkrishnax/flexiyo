import { z } from 'zod';
import { isValidIdOrShortId } from '../../core/base62.js';

export const createChatSchema = z
  .object({
    participantId: z
      .string()
      .min(1)
      .max(64)
      .refine((val) => isValidIdOrShortId(val), {
        message: 'participantId must be a valid UUID or Base62 short ID',
      })
      .optional(),
    participantProfileId: z.string().min(1).optional(),
  })
  .refine((data) => Boolean(data.participantId || data.participantProfileId), {
    message: 'participantId or participantProfileId is required',
  });

export const requestDecisionSchema = z.object({
  action: z.enum(['accept', 'reject']),
});

export const VALID_DISAPPEARING_TIMERS = [-1, 0, 3600, 21600, 86400, 604800] as const;

export const disappearingTimerSchema = z.object({
  timer: z.union([
    z.literal(0),
    z.literal(-1),
    z.literal(3600),
    z.literal(21600),
    z.literal(86400),
    z.literal(604800),
  ]),
});
