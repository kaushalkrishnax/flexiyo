import { z } from 'zod';
import { isValidIdOrShortId } from '../../core/base62.js';

const MAX_CIPHERTEXT_CHARS = 64 * 1024;
export const GROUP_ROLE_VALUES = ['admin', 'staff', 'regular', 'rookie'] as const;
export const GROUP_MEMBER_STATUS_VALUES = ['pending', 'active', 'rejected', 'banned'] as const;
export const MESSAGE_EFFECT_IDS = ['hearts', 'fire', 'water', 'pet_fur', 'sparkle'] as const;

export function countWords(value: string): number {
  const trimmed = value.trim();
  if (!trimmed) return 0;
  return trimmed.split(/\s+/).length;
}

export const createGroupSchema = z.object({
  name: z.string().trim().min(1).max(64).optional(),
  description: z
    .string()
    .trim()
    .max(240)
    .refine((val) => countWords(val) <= 20, {
      message: 'Group description must be 20 words or fewer',
    })
    .optional(),
  avatarUrl: z.string().trim().max(512).nullable().optional(),
  memberProfileIds: z.array(z.string().trim().min(1).max(128)).min(2).max(249),
  requireApproval: z.boolean().optional(),
});

export const updateGroupSchema = z.object({
  name: z.string().trim().min(1).max(64).optional(),
  description: z
    .string()
    .trim()
    .max(240)
    .refine((val) => countWords(val) <= 20, {
      message: 'Group description must be 20 words or fewer',
    })
    .nullable()
    .optional(),
  avatarUrl: z.string().trim().max(512).nullable().optional(),
  requireApproval: z.boolean().optional(),
  disappearingTimer: z.number().int().min(-1).max(604800).optional(),
});

export const updateGroupSettingsSchema = z.object({
  inviteEnabled: z.boolean().optional(),
  whoCanAddMembers: z.enum(['all', 'staff', 'admin']).optional(),
  whoCanEditInfo: z.enum(['all', 'staff', 'admin']).optional(),
});

export const addGroupMembersSchema = z.object({
  profileIds: z.array(z.string().trim().min(1).max(128)).min(1).max(50),
});

export const updateMemberRoleSchema = z.object({
  role: z.enum(GROUP_ROLE_VALUES),
});

export const updateMemberStatusSchema = z.object({
  status: z.enum(['active', 'rejected', 'banned']),
});

export const updateNicknameSchema = z.object({
  nickname: z.string().trim().max(32).nullable(),
});

export const updateNicknamePermissionSchema = z.object({
  nicknameEditOpen: z.boolean(),
});

export const updateGroupUserStateSchema = z.object({
  readReceiptsEnabled: z.boolean().optional(),
  typingIndicatorEnabled: z.boolean().optional(),
  isMuted: z.boolean().optional(),
  isRestricted: z.boolean().optional(),
  isBlocked: z.boolean().optional(),
});

export const groupKeyEnvelopeSchema = z.object({
  recipientDeviceId: z.number().int().positive(),
  ephemeralPublicKey: z.string().min(1),
  nonce: z.string().min(1),
  ciphertext: z.string().min(1),
  mac: z.string().min(1),
  vaultId: z.string().min(1).nullable().optional(),
});

export const publishGroupEpochSchema = z.object({
  epoch: z.number().int().positive(),
  vaultId: z.string().min(1).nullable().optional(),
  envelopes: z.array(groupKeyEnvelopeSchema).min(1),
});

export const addGroupEnvelopesSchema = z.object({
  envelopes: z.array(groupKeyEnvelopeSchema).min(1),
  vaultId: z.string().min(1).nullable().optional(),
});

export const groupMessageSchema = z.object({
  encryptionVersion: z.literal(2),
  id: z.string().min(1).max(64).refine((val) => isValidIdOrShortId(val), {
    message: 'Message ID must be a valid UUID or Base62 short ID',
  }),
  ciphertext: z.string().min(1).max(MAX_CIPHERTEXT_CHARS),
  nonce: z.string().min(1).max(128),
  authTag: z.string().min(1).max(128),
  keyEpoch: z.number().int().positive(),
  replyToId: z
    .string()
    .min(1)
    .max(64)
    .refine((val) => isValidIdOrShortId(val), {
      message: 'replyToId must be a valid UUID or Base62 short ID',
    })
    .nullable()
    .optional(),
  effectId: z.enum(MESSAGE_EFFECT_IDS).nullable().optional(),
  messageType: z.enum(['signal', 'gif', 'sticker', 'music']).optional(),
  isForwarded: z.boolean().optional(),
});

export const groupMessageEditSchema = z.object({
  encryptionVersion: z.literal(2),
  ciphertext: z.string().min(1).max(MAX_CIPHERTEXT_CHARS),
  nonce: z.string().min(1).max(128),
  authTag: z.string().min(1).max(128),
  keyEpoch: z.number().int().positive(),
});

export const groupReactionSchema = z.object({
  emoji: z.string().min(1).max(10),
});

export const groupBatchEnvelopesSchema = z.object({
  items: z
    .array(
      z.object({
        groupId: z.string().min(1).max(64).refine((val) => isValidIdOrShortId(val), {
          message: 'groupId must be a valid UUID or Base62 short ID',
        }),
        epoch: z.number().int().positive().nullable().optional(),
      }),
    )
    .min(1)
    .max(50),
});

export type CreateGroupInput = z.infer<typeof createGroupSchema>;
export type UpdateGroupInput = z.infer<typeof updateGroupSchema>;
export type UpdateGroupSettingsInput = z.infer<typeof updateGroupSettingsSchema>;
export type GroupKeyEnvelopeInput = z.infer<typeof groupKeyEnvelopeSchema>;
export type GroupMessageInput = z.infer<typeof groupMessageSchema>;
