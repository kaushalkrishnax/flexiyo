import { describe, expect, it } from 'vitest';
import { rowToMessageResponse } from '../src/modules/messages/messages.types.js';
import type { MessageRow } from '../src/types.js';

describe('rowToMessageResponse', () => {
  it('uses the public chat ID that is bound into message encryption', () => {
    const message = rowToMessageResponse({
      id: 'message-id',
      chat_id: '00000000-0000-0000-0000-000000000001',
      sender_profile_id: 'profile-id',
      type: 'signal',
      reply_to_id: null,
      created_at: 1,
      expires_at: null,
      ciphertext: 'ciphertext',
      nonce: 'nonce',
      auth_tag: 'tag',
      key_epoch: 1,
      delivered_at: null,
      read_at: null,
    } satisfies MessageRow);

    expect(message.chatId).toBe('0000000000000000000001');
  });
});
