import { z } from 'zod';

export const createReportSchema = z.object({
  type: z.enum(['message', 'chat', 'profile', 'flick']),
  contentId: z.string().trim().min(1).max(128),
  argon2idHash: z.string().trim().min(16).max(256),
});

export type CreateReportInput = z.infer<typeof createReportSchema>;
