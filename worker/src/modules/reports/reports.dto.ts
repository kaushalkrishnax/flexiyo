import { z } from 'zod';

export const createReportSchema = z.object({
  targetType: z.enum(['flick', 'profile', 'chat', 'message', 'group', 'group_message']),
  targetId: z.string().trim().min(1).max(128),
  reason: z.enum([
    'csae_csam',
    'harassment',
    'spam',
    'hate_speech',
    'nudity',
    'impersonation',
    'other',
  ]),
  details: z.string().trim().max(1000).optional(),
  context: z.record(z.string(), z.unknown()).optional(),
});

export type CreateReportInput = z.infer<typeof createReportSchema>;
