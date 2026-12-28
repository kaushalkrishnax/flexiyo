import type { SqlDatabase } from '../../core/db.js';
import type {
  CompanionPairingRequestRow,
  PairingSessionRow,
  PairingTokenRow,
} from '../../types.js';
import type { PairingRepository } from './pairing.repository.interface.js';

export class PairingTursoRepository implements PairingRepository {
  constructor(private readonly db: SqlDatabase) {}

  async insertPairingToken(params: {
    id: string;
    userId: string;
    initiatorDeviceId: number;
    manualCode: string;
    encryptedKeyBundle: string;
    nowSec: number;
    expiresAt: number;
  }): Promise<boolean> {
    const inserted = await this.db
      .prepare(
        `INSERT INTO pairing_tokens
           (id, user_id, initiator_device_id, manual_code, encrypted_key_bundle, created_at, expires_at)
         SELECT ?, ?, ?, ?, ?, ?, ?
         WHERE (
           SELECT COUNT(*) FROM pairing_tokens
           WHERE user_id = ? AND claimed_at IS NULL AND expires_at > ?
         ) < 5`,
      )
      .bind(
        params.id,
        params.userId,
        params.initiatorDeviceId,
        params.manualCode,
        params.encryptedKeyBundle,
        params.nowSec,
        params.expiresAt,
        params.userId,
        params.nowSec,
      )
      .run();
    return (inserted.meta.changes ?? 0) > 0;
  }

  async claimPairingToken(
    nowSec: number,
    pairingId: string | null,
    normalizedCode: string | null,
  ): Promise<PairingTokenRow | null> {
    return this.db
      .prepare(
        `UPDATE pairing_tokens
         SET claimed_at = ?
         WHERE claimed_at IS NULL
           AND expires_at > ?
           AND ((? IS NOT NULL AND id = ?) OR (? IS NOT NULL AND manual_code = ?))
         RETURNING *`,
      )
      .bind(nowSec, nowSec, pairingId, pairingId, normalizedCode, normalizedCode)
      .first<PairingTokenRow>();
  }

  async countActiveOrPendingDevices(userId: string): Promise<number> {
    const row = await this.db
      .prepare(
        `SELECT COUNT(*) AS cnt FROM user_sessions
         WHERE user_id = ? AND status IN ('active', 'pending') AND identity_public_key IS NOT NULL`,
      )
      .bind(userId)
      .first<{ cnt: number }>();
    return row?.cnt ?? 0;
  }

  async findUserWithPrimaryUsername(userId: string) {
    return this.db
      .prepare(
        `SELECT u.id, COALESCE(up.username, 'user') AS username, u.email, u.created_at
         FROM users u
         LEFT JOIN user_profiles up ON up.user_id = u.id AND up.profile_number = 1
         WHERE u.id = ? LIMIT 1`,
      )
      .bind(userId)
      .first<{
        id: string;
        username: string;
        email: string | null;
        created_at: number;
      }>();
  }

  async upsertClaimedDevice(params: {
    userId: string;
    installationId: string;
    nowSec: number;
    identityPublicKey: string;
    sessionDeviceHash: string;
  }): Promise<number | null> {
    const row = await this.db
      .prepare(
        `INSERT INTO user_sessions
           (user_id, installation_id, status, created_at, identity_public_key, session_device_hash)
         VALUES (?, ?, 'active', ?, ?, ?)
         ON CONFLICT(user_id, installation_id) DO UPDATE SET
           status = 'active',
           revoked_at = NULL,
           identity_public_key = excluded.identity_public_key,
           session_device_hash = excluded.session_device_hash
         RETURNING id`,
      )
      .bind(
        params.userId,
        params.installationId,
        params.nowSec,
        params.identityPublicKey,
        params.sessionDeviceHash,
      )
      .first<{ id: number }>();
    return row?.id ?? null;
  }

  async insertPairingSession(params: {
    id: string;
    userId: string;
    initiatorDeviceId: number;
    initiatorEphemeralPublic: string;
    nowSec: number;
    expiresAt: number;
  }): Promise<boolean> {
    const inserted = await this.db
      .prepare(
        `INSERT INTO pairing_sessions
           (id, user_id, initiator_device_id, initiator_ephemeral_public,
            status, created_at, expires_at)
         SELECT ?, ?, ?, ?, 'pending', ?, ?
         WHERE (
           SELECT COUNT(*) FROM pairing_sessions
           WHERE user_id = ? AND status IN ('pending', 'joined') AND expires_at > ?
         ) < 3`,
      )
      .bind(
        params.id,
        params.userId,
        params.initiatorDeviceId,
        params.initiatorEphemeralPublic,
        params.nowSec,
        params.expiresAt,
        params.userId,
        params.nowSec,
      )
      .run();
    return (inserted.meta.changes ?? 0) > 0;
  }

  async findPendingPairingSession(
    id: string,
    userId: string,
    nowSec: number,
  ): Promise<PairingSessionRow | null> {
    return this.db
      .prepare(
        `SELECT * FROM pairing_sessions
         WHERE id = ? AND user_id = ? AND status = 'pending' AND expires_at > ?`,
      )
      .bind(id, userId, nowSec)
      .first<PairingSessionRow>();
  }

  async installationExists(userId: string, installationId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT id FROM user_sessions WHERE user_id = ? AND installation_id = ?')
      .bind(userId, installationId)
      .first<{ id: number }>();
    return Boolean(row);
  }

  async joinPairingSession(params: {
    id: string;
    userId: string;
    installationId: string;
    identityPublicKey: string;
    joinedEphemeralPublic: string;
    nonce: string;
    ciphertext: string;
    mac: string;
    nowSec: number;
  }): Promise<boolean> {
    const updated = await this.db
      .prepare(
        `UPDATE pairing_sessions
         SET status = 'joined', joined_installation_id = ?, joined_identity_public = ?,
             joined_ephemeral_public = ?, joined_nonce = ?, joined_ciphertext = ?, joined_mac = ?
         WHERE id = ? AND user_id = ? AND status = 'pending' AND expires_at > ?`,
      )
      .bind(
        params.installationId,
        params.identityPublicKey,
        params.joinedEphemeralPublic,
        params.nonce,
        params.ciphertext,
        params.mac,
        params.id,
        params.userId,
        params.nowSec,
      )
      .run();
    return (updated.meta.changes ?? 0) > 0;
  }

  async findPairingSession(id: string, userId: string): Promise<PairingSessionRow | null> {
    return this.db
      .prepare('SELECT * FROM pairing_sessions WHERE id = ? AND user_id = ?')
      .bind(id, userId)
      .first<PairingSessionRow>();
  }

  async expirePairingSession(id: string, nowSec: number): Promise<void> {
    await this.db
      .prepare(
        `UPDATE pairing_sessions SET status = 'expired'
         WHERE id = ? AND status IN ('pending', 'joined') AND expires_at <= ?`,
      )
      .bind(id, nowSec)
      .run();
  }

  async approvePairingSession(params: {
    id: string;
    userId: string;
    joinedInstallation: string;
    joinedIdentityPublic: string;
    nowSec: number;
    maxDevices: number;
  }): Promise<number | null> {
    const results = await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO user_sessions
             (user_id, installation_id, status, created_at, identity_public_key)
           SELECT ?, ?, 'active', ?, ?
           WHERE EXISTS (
             SELECT 1 FROM pairing_sessions
             WHERE id = ? AND user_id = ? AND status = 'joined' AND expires_at > ?
           )
           AND (SELECT COUNT(*) FROM user_sessions
                WHERE user_id = ? AND status IN ('active', 'pending') AND identity_public_key IS NOT NULL) < ?
           RETURNING id`,
        )
        .bind(
          params.userId,
          params.joinedInstallation,
          params.nowSec,
          params.joinedIdentityPublic,
          params.id,
          params.userId,
          params.nowSec,
          params.userId,
          params.maxDevices,
        ),
      this.db
        .prepare(
          `UPDATE pairing_sessions
           SET status = 'approved',
               approved_device_id = (
                 SELECT id FROM user_sessions WHERE user_id = ? AND installation_id = ?
               ),
               approved_at = ?
           WHERE id = ? AND user_id = ? AND status = 'joined' AND expires_at > ?`,
        )
        .bind(
          params.userId,
          params.joinedInstallation,
          params.nowSec,
          params.id,
          params.userId,
          params.nowSec,
        ),
    ]);

    const approvedDevice = results[0].results?.[0] as { id?: number } | undefined;
    if (!approvedDevice?.id || (results[1].meta.changes ?? 0) !== 1) {
      return null;
    }
    return approvedDevice.id;
  }

  async cancelPairingSession(
    id: string,
    userId: string,
    initiatorDeviceId: number,
  ): Promise<boolean> {
    const result = await this.db
      .prepare(
        `UPDATE pairing_sessions SET status = 'cancelled'
         WHERE id = ? AND user_id = ? AND initiator_device_id = ?
           AND status IN ('pending', 'joined')`,
      )
      .bind(id, userId, initiatorDeviceId)
      .run();
    return (result.meta.changes ?? 0) > 0;
  }

  async insertCompanionRequest(params: {
    id: string;
    manualCode: string;
    installationId: string;
    identityPublicKey: string;
    ephemeralPublicKey: string;
    deviceName: string | null;
    platform: string | null;
    nowSec: number;
    expiresAt: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO companion_pairing_requests (
           id, manual_code, status, installation_id, identity_public_key,
           ephemeral_public_key, device_name, platform, created_at, expires_at
         ) VALUES (?, ?, 'pending', ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(
        params.id,
        params.manualCode,
        params.installationId,
        params.identityPublicKey,
        params.ephemeralPublicKey,
        params.deviceName,
        params.platform,
        params.nowSec,
        params.expiresAt,
      )
      .run();
  }

  async findPendingCompanionRequest(params: {
    nowSec: number;
    sessionId: string | null;
    manualCode: string | null;
  }): Promise<CompanionPairingRequestRow | null> {
    return this.db
      .prepare(
        `SELECT * FROM companion_pairing_requests
         WHERE status = 'pending' AND expires_at > ?
           AND ((? IS NOT NULL AND id = ?) OR (? IS NOT NULL AND manual_code = ?))
         LIMIT 1`,
      )
      .bind(
        params.nowSec,
        params.sessionId,
        params.sessionId,
        params.manualCode,
        params.manualCode,
      )
      .first<CompanionPairingRequestRow>();
  }

  async findPendingCompanionById(
    id: string,
    nowSec: number,
  ): Promise<CompanionPairingRequestRow | null> {
    return this.db
      .prepare(
        `SELECT * FROM companion_pairing_requests
         WHERE id = ? AND status = 'pending' AND expires_at > ? LIMIT 1`,
      )
      .bind(id, nowSec)
      .first<CompanionPairingRequestRow>();
  }

  async upsertCompanionDevice(params: {
    userId: string;
    installationId: string;
    deviceName: string | null;
    platform: string | null;
    nowSec: number;
    identityPublicKey: string;
  }): Promise<number | null> {
    const row = await this.db
      .prepare(
        `INSERT INTO user_sessions (
           user_id, installation_id, status, role, device_name, platform,
           created_at, last_seen_at, identity_public_key
         ) VALUES (?, ?, 'active', 'companion', ?, ?, ?, ?, ?)
         ON CONFLICT(user_id, installation_id) DO UPDATE SET
           status = 'active',
           role = 'companion',
           device_name = COALESCE(excluded.device_name, user_sessions.device_name),
           platform = COALESCE(excluded.platform, user_sessions.platform),
           last_seen_at = excluded.last_seen_at,
           revoked_at = NULL,
           identity_public_key = excluded.identity_public_key
         RETURNING id`,
      )
      .bind(
        params.userId,
        params.installationId,
        params.deviceName,
        params.platform,
        params.nowSec,
        params.nowSec,
        params.identityPublicKey,
      )
      .first<{ id: number }>();
    return row?.id ?? null;
  }

  async markCompanionApproved(params: {
    id: string;
    userId: string;
    approverDeviceId: number;
    approverEphemeralPublic: string;
    approvedDeviceId: number;
    encryptedSessionNonce: string;
    encryptedSessionCiphertext: string;
    encryptedSessionMac: string;
    nowSec: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `UPDATE companion_pairing_requests
         SET status = 'approved',
             user_id = ?,
             approver_device_id = ?,
             approver_ephemeral_public = ?,
             approved_device_id = ?,
             encrypted_session_nonce = ?,
             encrypted_session_ciphertext = ?,
             encrypted_session_mac = ?,
             approved_at = ?
         WHERE id = ? AND status = 'pending'`,
      )
      .bind(
        params.userId,
        params.approverDeviceId,
        params.approverEphemeralPublic,
        params.approvedDeviceId,
        params.encryptedSessionNonce,
        params.encryptedSessionCiphertext,
        params.encryptedSessionMac,
        params.nowSec,
        params.id,
      )
      .run();
  }

  async findCompanionById(id: string): Promise<CompanionPairingRequestRow | null> {
    return this.db
      .prepare('SELECT * FROM companion_pairing_requests WHERE id = ? LIMIT 1')
      .bind(id)
      .first<CompanionPairingRequestRow>();
  }

  async expireCompanionRequest(id: string): Promise<void> {
    await this.db
      .prepare(
        "UPDATE companion_pairing_requests SET status = 'expired' WHERE id = ? AND status = 'pending'",
      )
      .bind(id)
      .run();
  }

  async claimCompanionRequest(id: string, nowSec: number) {
    return this.db
      .prepare(
        `UPDATE companion_pairing_requests
         SET status = 'claimed',
             claimed_at = ?,
             encrypted_session_nonce = NULL,
             encrypted_session_ciphertext = NULL,
             encrypted_session_mac = NULL
         WHERE id = ? AND status = 'approved'
         RETURNING id, approved_device_id, history_r2_key`,
      )
      .bind(nowSec, id)
      .first<{ id: string; approved_device_id: number | null; history_r2_key: string | null }>();
  }

  async findCompanionHistoryRow(id: string) {
    return this.db
      .prepare(
        `SELECT id, user_id, status, history_r2_key
         FROM companion_pairing_requests WHERE id = ? LIMIT 1`,
      )
      .bind(id)
      .first<{
        id: string;
        user_id: string | null;
        status: string;
        history_r2_key: string | null;
      }>();
  }

  async setCompanionHistoryKey(id: string, r2Key: string, nowSec: number): Promise<void> {
    await this.db
      .prepare(
        `UPDATE companion_pairing_requests
         SET history_r2_key = ?, history_uploaded_at = ?
         WHERE id = ?`,
      )
      .bind(r2Key, nowSec, id)
      .run();
  }

  async clearCompanionHistoryKey(id: string): Promise<void> {
    await this.db
      .prepare('UPDATE companion_pairing_requests SET history_r2_key = NULL WHERE id = ?')
      .bind(id)
      .run();
  }
}
