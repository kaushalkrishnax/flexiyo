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

export interface DeviceKeyEnvelopeDto {
  chatId: string;
  epoch: number;
  ephemeralPublicKey: string;
  nonce: string;
  ciphertext: string;
  mac: string;
  vaultId?: string | null;
}

export interface KeysRepository {
  findChatForMember(chatId: string, profileId: string): Promise<KeyChatMember | null>;
  listEpochs(chatId: string): Promise<KeyEpochRow[]>;
  findProfileUserIds(profileIds: string[]): Promise<Map<string, string>>;
  countActiveDevicesPair(
    senderUserId: string,
    peerUserId: string,
  ): Promise<{ ownCount: number; peerCount: number }>;
  listActiveDeviceIds(userIds: string[]): Promise<number[]>;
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
  listEnvelopesForDevice(
    chatId: string,
    deviceId: number,
    epoch: number | null,
  ): Promise<DeviceKeyEnvelopeDto[]>;
  findChatsForMember(chatIds: string[], profileId: string): Promise<KeyChatMember[]>;
  listEnvelopesBatchForDevice(
    chatIds: string[],
    deviceId: number,
  ): Promise<DeviceKeyEnvelopeDto[]>;
}
