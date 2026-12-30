import type { SqlDatabase } from '../../core/db.js';
import type { KeyEnvelopeInput } from './keys.dto.js';
import type {
  DeviceKeyEnvelopeDto,
  KeyChatMember,
  KeyEpochRow,
  KeysRepository,
} from './keys.repository.interface.js';

export class KeysTursoRepository implements KeysRepository {
  constructor(private readonly db: SqlDatabase) {}

  async findChatForMember(chatId: string, profileId: string): Promise<KeyChatMember | null> {
    const row = await this.db
      .prepare(
        `SELECT id, profile_a_id, profile_b_id, key_epoch, key_rotation_required
         FROM chats
         WHERE id = ? AND (profile_a_id = ? OR profile_b_id = ?)
         LIMIT 1`,
      )
      .bind(chatId, profileId, profileId)
      .first<{
        id: string;
        profile_a_id: string;
        profile_b_id: string;
        key_epoch: number;
        key_rotation_required: number;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      profileAId: row.profile_a_id,
      profileBId: row.profile_b_id,
      keyEpoch: row.key_epoch,
      keyRotationRequired: row.key_rotation_required,
    };
  }

  async listEpochs(chatId: string): Promise<KeyEpochRow[]> {
    const rows = await this.db
      .prepare(
        `SELECT epoch, created_by_device_id, created_at, vault_id
         FROM chat_key_epochs WHERE chat_id = ? ORDER BY epoch ASC`,
      )
      .bind(chatId)
      .all<KeyEpochRow>();
    return rows.results ?? [];
  }

  async findProfileUserIds(profileIds: string[]): Promise<Map<string, string>> {
    const unique = [...new Set(profileIds.filter((id) => id.length > 0))];
    if (unique.length === 0) return new Map();
    const placeholders = unique.map(() => '?').join(', ');
    const rows = await this.db
      .prepare(`SELECT id, user_id FROM user_profiles WHERE id IN (${placeholders})`)
      .bind(...unique)
      .all<{ id: string; user_id: string }>();
    return new Map((rows.results ?? []).map((row) => [row.id, row.user_id]));
  }

  async countActiveDevicesPair(
    senderUserId: string,
    peerUserId: string,
  ): Promise<{ ownCount: number; peerCount: number }> {
    const row = await this.db
      .prepare(
        `SELECT
           (SELECT COUNT(*) FROM user_sessions
            WHERE user_id = ? AND status = 'active' AND identity_public_key IS NOT NULL) AS own_count,
           (SELECT COUNT(*) FROM user_sessions
            WHERE user_id = ? AND status = 'active' AND identity_public_key IS NOT NULL) AS peer_count`,
      )
      .bind(senderUserId, peerUserId)
      .first<{ own_count: number; peer_count: number }>();
    return {
      ownCount: row?.own_count ?? 0,
      peerCount: row?.peer_count ?? 0,
    };
  }

  async listActiveDeviceIds(userIds: string[]): Promise<number[]> {
    const unique = [...new Set(userIds)];
    if (unique.length === 0) return [];
    const placeholders = unique.map(() => '?').join(', ');
    const rows = await this.db
      .prepare(
        `SELECT id FROM user_sessions
         WHERE user_id IN (${placeholders})
           AND status = 'active'
           AND identity_public_key IS NOT NULL
         ORDER BY id`,
      )
      .bind(...unique)
      .all<{ id: number }>();
    return (rows.results ?? []).map((row) => row.id);
  }

  async publishEpoch(params: {
    chatId: string;
    expectedEpoch: number;
    newEpoch: number;
    senderDeviceId: number;
    vaultId?: string | null;
    envelopes: Array<KeyEnvelopeInput & { id: string }>;
    nowSec: number;
  }): Promise<boolean> {
    const statements = [
      this.db
        .prepare(
          `UPDATE chats
           SET key_epoch = ?, key_rotation_required = 0
           WHERE id = ? AND key_epoch = ?`,
        )
        .bind(params.newEpoch, params.chatId, params.expectedEpoch),
      this.db
        .prepare(
          `INSERT INTO chat_key_epochs
             (chat_id, epoch, created_by_device_id, created_at, vault_id)
           SELECT ?, ?, ?, ?, ?
           WHERE EXISTS (
             SELECT 1 FROM chats WHERE id = ? AND key_epoch = ?
           )`,
        )
        .bind(
          params.chatId,
          params.newEpoch,
          params.senderDeviceId,
          params.nowSec,
          params.vaultId ?? null,
          params.chatId,
          params.newEpoch,
        ),
      ...params.envelopes.map((envelope) =>
        this.db
          .prepare(
            `INSERT INTO device_key_envelopes
               (id, chat_id, epoch, recipient_device_id, sender_device_id,
                ephemeral_public_key, nonce, ciphertext, mac, created_at, vault_id)
             SELECT ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?
             WHERE EXISTS (
               SELECT 1 FROM chat_key_epochs
               WHERE chat_id = ? AND epoch = ?
             )`,
          )
          .bind(
            envelope.id,
            params.chatId,
            params.newEpoch,
            envelope.recipientDeviceId,
            params.senderDeviceId,
            envelope.ephemeralPublicKey,
            envelope.nonce,
            envelope.ciphertext,
            envelope.mac,
            params.nowSec,
            envelope.vaultId ?? params.vaultId ?? null,
            params.chatId,
            params.newEpoch,
          ),
      ),
    ];

    try {
      const results = await this.db.batch(statements);
      return (results[0].meta.changes ?? 0) === 1;
    } catch {
      return false;
    }
  }

  async getCurrentEpoch(chatId: string): Promise<number> {
    const row = await this.db
      .prepare('SELECT key_epoch FROM chats WHERE id = ?')
      .bind(chatId)
      .first<{ key_epoch: number }>();
    return row?.key_epoch ?? 0;
  }

  async epochExists(chatId: string, epoch: number): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT 1 AS ok FROM chat_key_epochs WHERE chat_id = ? AND epoch = ?')
      .bind(chatId, epoch)
      .first<{ ok: number }>();
    return Boolean(row);
  }

  async upsertEnvelopes(params: {
    chatId: string;
    epoch: number;
    senderDeviceId: number;
    vaultId?: string | null;
    envelopes: Array<KeyEnvelopeInput & { id: string }>;
    nowSec: number;
  }): Promise<number> {
    const results = await this.db.batch(
      params.envelopes.map((envelope) =>
        this.db
          .prepare(
            `INSERT INTO device_key_envelopes
               (id, chat_id, epoch, recipient_device_id, sender_device_id,
                ephemeral_public_key, nonce, ciphertext, mac, created_at, vault_id)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
             ON CONFLICT(chat_id, epoch, recipient_device_id) DO UPDATE SET
               sender_device_id = excluded.sender_device_id,
               ephemeral_public_key = excluded.ephemeral_public_key,
               nonce = excluded.nonce,
               ciphertext = excluded.ciphertext,
               mac = excluded.mac,
               vault_id = COALESCE(excluded.vault_id, device_key_envelopes.vault_id),
               created_at = excluded.created_at
             WHERE device_key_envelopes.ephemeral_public_key <> excluded.ephemeral_public_key
                OR device_key_envelopes.nonce <> excluded.nonce
                OR device_key_envelopes.ciphertext <> excluded.ciphertext
                OR device_key_envelopes.mac <> excluded.mac`,
          )
          .bind(
            envelope.id,
            params.chatId,
            params.epoch,
            envelope.recipientDeviceId,
            params.senderDeviceId,
            envelope.ephemeralPublicKey,
            envelope.nonce,
            envelope.ciphertext,
            envelope.mac,
            params.nowSec,
            envelope.vaultId ?? params.vaultId ?? null,
          ),
      ),
    );
    return results.reduce((sum, result) => sum + (result.meta.changes ?? 0), 0);
  }

  async listEnvelopesForDevice(
    chatId: string,
    deviceId: number,
    epoch: number | null,
  ): Promise<DeviceKeyEnvelopeDto[]> {
    const rows =
      epoch == null
        ? await this.db
            .prepare(
              `SELECT chat_id, epoch, ephemeral_public_key, nonce, ciphertext, mac, vault_id
               FROM device_key_envelopes
               WHERE chat_id = ? AND recipient_device_id = ?
               ORDER BY epoch ASC`,
            )
            .bind(chatId, deviceId)
            .all<Record<string, unknown>>()
        : await this.db
            .prepare(
              `SELECT chat_id, epoch, ephemeral_public_key, nonce, ciphertext, mac, vault_id
               FROM device_key_envelopes
               WHERE chat_id = ? AND recipient_device_id = ? AND epoch = ?`,
            )
            .bind(chatId, deviceId, Number.isInteger(epoch) ? epoch : -1)
            .all<Record<string, unknown>>();

    return (rows.results ?? []).map((row) => ({
      chatId: row.chat_id as string,
      epoch: row.epoch as number,
      ephemeralPublicKey: row.ephemeral_public_key as string,
      nonce: row.nonce as string,
      ciphertext: row.ciphertext as string,
      mac: row.mac as string,
      vaultId: (row.vault_id as string | null | undefined) ?? null,
    }));
  }

  async findChatsForMember(chatIds: string[], profileId: string): Promise<KeyChatMember[]> {
    const unique = [...new Set(chatIds.filter((id) => id.length > 0))];
    if (unique.length === 0) return [];
    const placeholders = unique.map(() => '?').join(', ');
    const rows = await this.db
      .prepare(
        `SELECT id, profile_a_id, profile_b_id, key_epoch, key_rotation_required
         FROM chats
         WHERE id IN (${placeholders}) AND (profile_a_id = ? OR profile_b_id = ?)`,
      )
      .bind(...unique, profileId, profileId)
      .all<{
        id: string;
        profile_a_id: string;
        profile_b_id: string;
        key_epoch: number;
        key_rotation_required: number;
      }>();
    return (rows.results ?? []).map((row) => ({
      id: row.id,
      profileAId: row.profile_a_id,
      profileBId: row.profile_b_id,
      keyEpoch: row.key_epoch,
      keyRotationRequired: row.key_rotation_required,
    }));
  }

  async listEnvelopesBatchForDevice(
    chatIds: string[],
    deviceId: number,
  ): Promise<DeviceKeyEnvelopeDto[]> {
    const unique = [...new Set(chatIds.filter((id) => id.length > 0))];
    if (unique.length === 0) return [];
    const placeholders = unique.map(() => '?').join(', ');
    const rows = await this.db
      .prepare(
        `SELECT chat_id, epoch, ephemeral_public_key, nonce, ciphertext, mac, vault_id
         FROM device_key_envelopes
         WHERE recipient_device_id = ? AND chat_id IN (${placeholders})
         ORDER BY chat_id ASC, epoch ASC`,
      )
      .bind(deviceId, ...unique)
      .all<Record<string, unknown>>();
    return (rows.results ?? []).map((row) => ({
      chatId: row.chat_id as string,
      epoch: row.epoch as number,
      ephemeralPublicKey: row.ephemeral_public_key as string,
      nonce: row.nonce as string,
      ciphertext: row.ciphertext as string,
      mac: row.mac as string,
      vaultId: (row.vault_id as string | null | undefined) ?? null,
    }));
  }
}
