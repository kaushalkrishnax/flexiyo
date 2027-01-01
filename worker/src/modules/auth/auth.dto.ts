import { z } from 'zod';

export const registerSchema = z.object({
  username: z
    .string()
    .trim()
    .toLowerCase()
    .min(3, 'Username must be at least 3 characters')
    .max(30, 'Username must be at most 30 characters')
    .regex(/^[a-z0-9_.]+$/, 'Username may only contain lowercase letters, numbers, underscores, and dots')
    .refine(
      (v) => !v.startsWith('.') && !v.endsWith('.'),
      'Username cannot start or end with a dot',
    ),
  password: z
    .string()
    .min(8, 'Password must be at least 8 characters')
    .max(128, 'Password must be at most 128 characters'),
  email: z.string().email().optional(),
  sessionDeviceHash: z.string().min(1).max(128).optional(),
});

export const loginSchema = z.object({
  username: z.string().min(1),
  password: z.string().min(1),
  sessionDeviceHash: z.string().min(1).max(128).optional(),
});

export const googleAuthSchema = z.object({
  idToken: z.string().min(1),
  sessionDeviceHash: z.string().min(1).max(128).optional(),
});

export interface RegisterInput {
  username: string;
  password: string;
  email?: string;
  sessionDeviceHash?: string;
}

export interface LoginInput {
  username: string;
  password: string;
  sessionDeviceHash?: string;
}

export interface GoogleAuthInput {
  idToken: string;
  sessionDeviceHash?: string;
}
