import { z } from 'zod';

export const respondRequestSchema = z.object({
  action: z.enum(['accept', 'decline']),
});

export const createMessageRequestSchema = z.object({
  receiverProfileId: z.string().min(1),
  content: z.string().trim().min(1).max(2000),
});

export interface CreateMessageRequestInput {
  myProfileId: string;
  myUserId: string;
  receiverProfileId: string;
  content: string;
}

export interface RespondRequestInput {
  myProfileId: string;
  requestId: string;
  action: 'accept' | 'decline';
}
