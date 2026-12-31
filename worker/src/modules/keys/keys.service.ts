import { AppError } from '../../core/app-error.js';
import { uuidToBase62 } from '../../core/base62.js';
import type { Clock } from '../../core/clock.js';
import { generateId } from '../../ports/crypto.port.js';
import { parseEnvelopeList, type KeyEnvelopeInput } from './keys.dto.js';
import type { KeysRepository } from './keys.repository.interface.js';

export class KeysService {
  constructor(
    private readonly keysRepo: KeysRepository,
    private readonly clock: Clock,
  ) {}

  async listKeyEpochs(chatId: string, profileId: string) {
    const chat = await this.keysRepo.findChatForMember(chatId, profileId);
    if (!chat) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }
    const epochs = await this.keysRepo.listEpochs(chatId);
    return {
      chatId: uuidToBase62(chatId),
      currentEpoch: chat.keyEpoch,
      keyRotationRequired: chat.keyRotationRequired === 1,
      epochs,
    };
  }

  async publishEpoch(params: {
    chatId: string;
    userId: string;
    profileId: string;
    senderDeviceId: number;
    epoch: number;
    vaultId?: string | null;
    envelopes: KeyEnvelopeInput[];
  }) {
    const chat = await this.keysRepo.findChatForMember(params.chatId, params.profileId);
    if (!chat) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }

    const parsedEnvelopes = parseEnvelopeList(params.envelopes);
    if (!parsedEnvelopes.ok) {
      throw new AppError('INVALID_ENVELOPE', parsedEnvelopes.error, 400);
    }

    if (params.epoch !== chat.keyEpoch + 1) {
      throw new AppError('epoch_conflict', 'epoch_conflict', 409, {
        legacyBody: {
          error: 'epoch_conflict',
          currentEpoch: chat.keyEpoch,
        },
      });
    }

    const peerProfileId =
      chat.profileAId === params.profileId ? chat.profileBId : chat.profileAId;
    const owners = await this.keysRepo.findProfileUserIds([params.profileId, peerProfileId]);
    const senderUserId = owners.get(params.profileId) ?? params.userId;
    const peerUserId = owners.get(peerProfileId);
    if (!peerUserId) {
      throw new AppError('peer_profile_not_found', 'peer_profile_not_found', 409);
    }

    const counts = await this.keysRepo.countActiveDevicesPair(senderUserId, peerUserId);
    if (counts.ownCount < 1 || counts.peerCount < 1) {
      throw new AppError(
        'both_participants_need_active_v2_devices',
        'both_participants_need_active_v2_devices',
        409,
      );
    }

    const allowed = new Set(
      await this.keysRepo.listActiveDeviceIds([senderUserId, peerUserId]),
    );
    for (const envelope of parsedEnvelopes.rows) {
      if (!allowed.has(envelope.recipientDeviceId)) {
        throw new AppError('unknown_device', 'unknown_device', 400, {
          legacyBody: { error: 'unknown_device', deviceId: envelope.recipientDeviceId },
        });
      }
    }
    const missing = [...allowed].filter(
      (deviceId) => !parsedEnvelopes.rows.some((row) => row.recipientDeviceId === deviceId),
    );
    if (missing.length > 0) {
      throw new AppError('missing_device_envelopes', 'missing_device_envelopes', 409, {
        legacyBody: { error: 'missing_device_envelopes', missingDeviceIds: missing },
      });
    }

    const ok = await this.keysRepo.publishEpoch({
      chatId: params.chatId,
      expectedEpoch: chat.keyEpoch,
      newEpoch: params.epoch,
      senderDeviceId: params.senderDeviceId,
      vaultId: params.vaultId ?? null,
      envelopes: parsedEnvelopes.rows.map((env) => ({ ...env, id: generateId() })),
      nowSec: this.clock.nowSeconds(),
    });

    if (!ok) {
      const currentEpoch = await this.keysRepo.getCurrentEpoch(params.chatId);
      throw new AppError('epoch_conflict', 'epoch_conflict', 409, {
        legacyBody: { error: 'epoch_conflict', currentEpoch },
      });
    }

    return {
      chatId: uuidToBase62(params.chatId),
      epoch: params.epoch,
      envelopes: parsedEnvelopes.rows.length,
    };
  }

  async addEnvelopes(params: {
    chatId: string;
    userId: string;
    profileId: string;
    senderDeviceId: number;
    epoch: number;
    vaultId?: string | null;
    envelopes: KeyEnvelopeInput[];
  }) {
    const chat = await this.keysRepo.findChatForMember(params.chatId, params.profileId);
    if (!chat) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }

    const parsedEnvelopes = parseEnvelopeList(params.envelopes);
    if (!parsedEnvelopes.ok) {
      throw new AppError('INVALID_ENVELOPE', parsedEnvelopes.error, 400);
    }

    if (params.epoch > chat.keyEpoch || params.epoch <= 0) {
      throw new AppError('unknown_epoch', 'unknown_epoch', 409, {
        legacyBody: { error: 'unknown_epoch', currentEpoch: chat.keyEpoch },
      });
    }

    const exists = await this.keysRepo.epochExists(params.chatId, params.epoch);
    if (!exists) {
      throw new AppError('epoch_not_found', 'epoch_not_found', 404);
    }

    const allowed = new Set(await this.keysRepo.listActiveDeviceIds([params.userId]));
    for (const envelope of parsedEnvelopes.rows) {
      if (!allowed.has(envelope.recipientDeviceId)) {
        throw new AppError('unknown_device', 'unknown_device', 400, {
          legacyBody: { error: 'unknown_device', deviceId: envelope.recipientDeviceId },
        });
      }
    }

    const added = await this.keysRepo.upsertEnvelopes({
      chatId: params.chatId,
      epoch: params.epoch,
      senderDeviceId: params.senderDeviceId,
      vaultId: params.vaultId ?? null,
      envelopes: parsedEnvelopes.rows.map((env) => ({ ...env, id: generateId() })),
      nowSec: this.clock.nowSeconds(),
    });

    return { added };
  }

  async listEnvelopes(params: {
    chatId: string;
    profileId: string;
    deviceId: number;
    epoch: number | null;
  }) {
    const chat = await this.keysRepo.findChatForMember(params.chatId, params.profileId);
    if (!chat) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }
    const storedEnvelopes = await this.keysRepo.listEnvelopesForDevice(
      params.chatId,
      params.deviceId,
      params.epoch,
    );
    return {
      chatId: uuidToBase62(params.chatId),
      currentEpoch: chat.keyEpoch,
      envelopes: storedEnvelopes.map((envelope) => ({
        ...envelope,
        chatId: uuidToBase62(envelope.chatId),
      })),
    };
  }

  async listEnvelopesBatch(params: {
    items: Array<{ chatId: string; epoch?: number | null }>;
    profileId: string;
    deviceId: number;
  }) {
    const requestedChatIds = [...new Set(params.items.map((item) => item.chatId))];
    const chats = await this.keysRepo.findChatsForMember(requestedChatIds, params.profileId);
    const allowedChatIds = chats.map((c) => c.id);
    if (allowedChatIds.length === 0) {
      return { envelopes: [], currentEpochs: {} as Record<string, number> };
    }

    const wantedEpochsByChat = new Map<string, Set<number> | null>();
    for (const item of params.items) {
      if (!allowedChatIds.includes(item.chatId)) continue;
      if (item.epoch == null) {
        wantedEpochsByChat.set(item.chatId, null);
      } else {
        const existing = wantedEpochsByChat.get(item.chatId);
        if (existing === null) continue;
        if (existing) {
          existing.add(item.epoch);
        } else {
          wantedEpochsByChat.set(item.chatId, new Set([item.epoch]));
        }
      }
    }

    const allEnvelopes = await this.keysRepo.listEnvelopesBatchForDevice(
      allowedChatIds,
      params.deviceId,
    );
    const filtered = allEnvelopes.filter((env) => {
      const wanted = wantedEpochsByChat.get(env.chatId);
      if (wanted === undefined) return false;
      return wanted === null || wanted.has(env.epoch);
    }).map((envelope) => ({
      ...envelope,
      chatId: uuidToBase62(envelope.chatId),
    }));

    const currentEpochs: Record<string, number> = {};
    for (const chat of chats) {
      currentEpochs[uuidToBase62(chat.id)] = chat.keyEpoch;
    }

    return { envelopes: filtered, currentEpochs };
  }
}
