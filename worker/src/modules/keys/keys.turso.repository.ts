import type { SqlDatabase } from '../../core/db.js';
import type { KeyEnvelopeInput } from './keys.dto.js';
import type {
  ChatKeyEnvelopeDto,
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

  async listIdentityUserIds(userIds: string[]): Promise<string[]> {
    const unique = [...new Set(userIds)];
    if (unique.length === 0) return [];
    const placeholders = unique.map(() => '?').join(', ');
    const rows = await this.db
      .prepare(
        `SELECT DISTINCT ik.user_id
         FROM user_identity_keys ik
         JOIN user_key_vault v
           ON v.user_id = ik.user_id AND v.vault_id = ik.vault_id
         WHERE ik.user_id IN (${placeholders}) AND v.purged_at IS NULL`,
      )
      .bind(...unique)
      .all<{ user_id: string }>();
    return (rows.results ?? []).map((row) => row.user_id);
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
            `INSERT INTO chat_key_envelopes
               (id, chat_id, epoch, recipient_user_id, sender_device_id,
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
            envelope.recipientUserId,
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
            `INSERT INTO chat_key_envelopes
               (id, chat_id, epoch, recipient_user_id, sender_device_id,
                ephemeral_public_key, nonce, ciphertext, mac, created_at, vault_id)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
             ON CONFLICT(chat_id, epoch, recipient_user_id) DO UPDATE SET
               sender_device_id = excluded.sender_device_id,
               ephemeral_public_key = excluded.ephemeral_public_key,
               nonce = excluded.nonce,
               ciphertext = excluded.ciphertext,
               mac = excluded.mac,
               vault_id = COALESCE(excluded.vault_id, chat_key_envelopes.vault_id),
               created_at = excluded.created_at
             WHERE chat_key_envelopes.ephemeral_public_key <> excluded.ephemeral_public_key
                OR chat_key_envelopes.nonce <> excluded.nonce
                OR chat_key_envelopes.ciphertext <> excluded.ciphertext
                OR chat_key_envelopes.mac <> excluded.mac`,
          )
          .bind(
            envelope.id,
            params.chatId,
            params.epoch,
            envelope.recipientUserId,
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

  async listEnvelopesForUser(
    chatId: string,
    userId: string,
    epoch: number | null,
    legacyDeviceId: number,
  ): Promise<ChatKeyEnvelopeDto[]> {
    const epochClause = epoch == null ? '' : ' AND epoch = ?';
    const rows = await this.db
      .prepare(
        `SELECT chat_id, epoch, recipient_user_id, ephemeral_public_key, nonce, ciphertext, mac, vault_id, 0 AS legacy
         FROM chat_key_envelopes
         WHERE chat_id = ? AND recipient_user_id = ?${epochClause}
         UNION ALL
         SELECT chat_id, epoch, ? AS recipient_user_id, ephemeral_public_key, nonce, ciphertext, mac, vault_id, 1 AS legacy
         FROM legacy_chat_key_envelopes
         WHERE chat_id = ? AND recipient_device_id = ?${epochClause}
           AND NOT EXISTS (
             SELECT 1 FROM chat_key_envelopes e
             WHERE e.chat_id = legacy_chat_key_envelopes.chat_id
               AND e.epoch = legacy_chat_key_envelopes.epoch
               AND e.recipient_user_id = ?
           )
         ORDER BY epoch ASC`,
      )
      .bind(
        chatId,
        userId,
        ...(epoch == null ? [] : [Number.isInteger(epoch) ? epoch : -1]),
        userId,
        chatId,
        legacyDeviceId,
        ...(epoch == null ? [] : [Number.isInteger(epoch) ? epoch : -1]),
        userId,
      )
      .all<Record<string, unknown>>();
    return (rows.results ?? []).map((row) => mapEnvelopeRow(row, legacyDeviceId));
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

  async listEnvelopesBatchForUser(
    chatIds: string[],
    userId: string,
    legacyDeviceId: number,
  ): Promise<ChatKeyEnvelopeDto[]> {
    const unique = [...new Set(chatIds.filter((id) => id.length > 0))];
    if (unique.length === 0) return [];
    const placeholders = unique.map(() => '?').join(', ');
    const rows = await this.db
      .prepare(
        `SELECT chat_id, epoch, recipient_user_id, ephemeral_public_key, nonce, ciphertext, mac, vault_id, 0 AS legacy
         FROM chat_key_envelopes
         WHERE recipient_user_id = ? AND chat_id IN (${placeholders})
         UNION ALL
         SELECT e.chat_id, e.epoch, ? AS recipient_user_id, e.ephemeral_public_key, e.nonce, e.ciphertext, e.mac, e.vault_id, 1 AS legacy
         FROM legacy_chat_key_envelopes e
         WHERE e.recipient_device_id = ? AND e.chat_id IN (${placeholders})
           AND NOT EXISTS (
             SELECT 1 FROM chat_key_envelopes n
             WHERE n.chat_id = e.chat_id AND n.epoch = e.epoch AND n.recipient_user_id = ?
           )
         ORDER BY chat_id ASC, epoch ASC`,
      )
      .bind(userId, ...unique, userId, legacyDeviceId, ...unique, userId)
      .all<Record<string, unknown>>();
    return (rows.results ?? []).map((row) => mapEnvelopeRow(row, legacyDeviceId));
  }
}

function mapEnvelopeRow(
  row: Record<string, unknown>,
  legacyDeviceId: number,
): ChatKeyEnvelopeDto & { recipientDeviceId?: number } {
  return {
    chatId: row.chat_id as string,
    epoch: row.epoch as number,
    recipientUserId: row.recipient_user_id as string,
    ephemeralPublicKey: row.ephemeral_public_key as string,
    nonce: row.nonce as string,
    ciphertext: row.ciphertext as string,
    mac: row.mac as string,
    vaultId: (row.vault_id as string | null | undefined) ?? null,
    legacy: row.legacy === 1,
    ...(row.legacy === 1 ? { recipientDeviceId: legacyDeviceId } : {}),
  };
}
