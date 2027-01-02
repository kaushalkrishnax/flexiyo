import { z } from 'zod';

export const REPORT_REASONS = [
  'csae_csam',
  'harassment',
  'hate_speech',
  'nudity',
  'spam',
  'impersonation',
  'other',
] as const;

export const createReportSchema = z
  .object({
    type: z.enum(['message', 'chat', 'profile', 'flick']),
    contentId: z.string().trim().min(1).max(128),
    reason: z.enum(REPORT_REASONS),
    details: z.string().max(1000).optional(),
  })
  .strict();

export type CreateReportInput = z.infer<typeof createReportSchema>;
