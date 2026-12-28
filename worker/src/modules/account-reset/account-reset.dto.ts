import { z } from 'zod';

export const scheduleResetSchema = z.object({
  includeExport: z.boolean().default(false),
});

export type ScheduleResetInput = z.infer<typeof scheduleResetSchema>;
