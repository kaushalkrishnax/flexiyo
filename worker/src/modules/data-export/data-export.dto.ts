import { z } from 'zod';

export const gateUnlockSchema = z.object({
  token: z.string().min(20).max(256),
  password: z.string().min(1).max(256),
});

export type GateUnlockInput = z.infer<typeof gateUnlockSchema>;
