import type { KeyEnvelopeInput } from './keys.dto.js';

export interface KeyChatMember {
  id: string;
  profileAId: string;
  profileBId: string;
  keyEpoch: number;
  keyRotationRequired: number;
}

export interface KeyEpochRow {
  epoch: number;
  created_by_device_id: number | null;
  created_at: number;
  vault_id?: string | null;
}

export interface ChatKeyEnvelopeDto {
  chatId: string;
  epoch: number;
  recipientUserId?: string;
  ephemeralPublicKey: string;
  nonce: string;
  ciphertext: string;
  mac: string;
  vaultId?: string | null;
  legacy?: boolean;
}

export interface KeysRepository {
  findChatForMember(chatId: string, profileId: string): Promise<KeyChatMember | null>;
  listEpochs(chatId: string): Promise<KeyEpochRow[]>;
  findProfileUserIds(profileIds: string[]): Promise<Map<string, string>>;
  listIdentityUserIds(userIds: string[]): Promise<string[]>;
  publishEpoch(params: {
    chatId: string;
    expectedEpoch: number;
    newEpoch: number;
    senderDeviceId: number;
    vaultId?: string | null;
    envelopes: Array<KeyEnvelopeInput & { id: string }>;
    nowSec: number;
  }): Promise<boolean>;
  getCurrentEpoch(chatId: string): Promise<number>;
  epochExists(chatId: string, epoch: number): Promise<boolean>;
  upsertEnvelopes(params: {
    chatId: string;
    epoch: number;
    senderDeviceId: number;
    vaultId?: string | null;
    envelopes: Array<KeyEnvelopeInput & { id: string }>;
    nowSec: number;
  }): Promise<number>;
  listEnvelopesForUser(
    chatId: string,
    userId: string,
    epoch: number | null,
    legacyDeviceId: number,
  ): Promise<ChatKeyEnvelopeDto[]>;
  findChatsForMember(chatIds: string[], profileId: string): Promise<KeyChatMember[]>;
  listEnvelopesBatchForUser(
    chatIds: string[],
    userId: string,
    legacyDeviceId: number,
  ): Promise<ChatKeyEnvelopeDto[]>;
}
