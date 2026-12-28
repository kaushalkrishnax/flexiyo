import { z } from 'zod';
import { PROFILE_USERNAME_REGEX } from './profiles.types.js';

export const bioLinkSchema = z.object({
  label: z.string().trim().min(1).max(40),
  url: z
    .string()
    .trim()
    .url()
    .max(300)
    .refine((v) => v.startsWith('https://') || v.startsWith('http://'), {
      message: 'URL must start with http:// or https://',
    }),
});

export const createProfileSchema = z.object({
  username: z
    .string()
    .trim()
    .regex(
      PROFILE_USERNAME_REGEX,
      'Username must be 3-24 lowercase characters (a-z, 0-9, ., _)',
    ),
  name: z.string().trim().max(60).nullable().optional(),
  pronouns: z.array(z.string().trim().min(1).max(20)).max(5).nullable().optional(),
  bio_work: z.string().trim().max(80).nullable().optional(),
  bio_text: z.string().trim().max(500).nullable().optional(),
  bio_links: z.array(bioLinkSchema).max(5).nullable().optional(),
  based_in: z.string().trim().max(60).nullable().optional(),
});

export const updateProfileSchema = createProfileSchema.partial().extend({
  profile_type: z.enum(['user', 'creator', 'business']).optional(),
  is_private: z.boolean().optional(),
});

export type CreateProfileInput = z.infer<typeof createProfileSchema>;
export type UpdateProfileInput = z.infer<typeof updateProfileSchema>;
