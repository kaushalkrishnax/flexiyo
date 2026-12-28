import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import type { AppConfig } from '../../core/config.js';
import { generateId, signJWT } from '../../ports/crypto.port.js';
import type { StoragePort } from '../../ports/storage.port.js';
import { MAX_ACTIVE_DEVICES } from '../devices/devices.types.js';
import { validateKeyEnvelope, validatePublicKey } from '../keys/keys.validation.js';
import type { PairingRepository } from './pairing.repository.interface.js';

const SESSION_TTL_SECONDS = 30 * 24 * 60 * 60;
export const MAX_HISTORY_TRANSFER_BYTES = 10 * 1024 * 1024;

function generateManualCode(): string {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const bytes = new Uint8Array(8);
  crypto.getRandomValues(bytes);
  let out = '';
  for (let i = 0; i < 8; i++) {
    if (i === 4) out += '-';
    out += alphabet[bytes[i] % alphabet.length];
  }
  return out;
}

export interface PairingSessionCreator {
  createSession(params: {
    userId: string;
    jti: string;
    deviceId?: number | null;
    sessionDeviceHash: string;
    isPaired?: boolean;
    role?: 'primary' | 'companion';
    deviceName?: string | null;
    platform?: string | null;
  }): Promise<void>;
}

export class PairingService {
  constructor(
    private readonly pairingRepo: PairingRepository,
    private readonly sessionCreator: PairingSessionCreator,
    private readonly storage: StoragePort,
    private readonly config: Pick<AppConfig, 'jwtSecret'>,
    private readonly clock: Clock,
  ) {}

  async initToken(userId: string, initiatorDeviceId: number, encryptedKeyBundle: string) {
    const now = this.clock.nowSeconds();
    const expiresAt = now + 180;
    const pairingId = generateId();
    const manualCode = generateManualCode();

    const ok = await this.pairingRepo.insertPairingToken({
      id: pairingId,
      userId,
      initiatorDeviceId,
      manualCode,
      encryptedKeyBundle,
      nowSec: now,
      expiresAt,
    });
    if (!ok) {
      throw new AppError('TOO_MANY_TOKENS', 'Too many active pairing tokens', 429);
    }
    return { pairingId, manualCode, expiresAt };
  }

  async claimToken(params: {
    pairingId?: string;
    manualCode?: string;
    installationId: string;
    identityPublicKey: string;
    sessionDeviceHash: string;
  }) {
    if (!validatePublicKey(params.identityPublicKey)) {
      throw new AppError('INVALID_CLAIM', 'Invalid pairing claim payload', 400);
    }
    const now = this.clock.nowSeconds();
    const claimed = await this.pairingRepo.claimPairingToken(
      now,
      params.pairingId?.trim() ?? null,
      params.manualCode?.trim().toUpperCase() ?? null,
    );
    if (!claimed) {
      throw new AppError(
        'TOKEN_INVALID',
        'Pairing token is invalid, expired, or already claimed',
        404,
      );
    }

    const activeCount = await this.pairingRepo.countActiveOrPendingDevices(claimed.user_id);
    if (activeCount >= MAX_ACTIVE_DEVICES) {
      throw new AppError(
        'device_limit_reached',
        `An account may have at most ${MAX_ACTIVE_DEVICES} active devices`,
        409,
        {
          legacyBody: {
            error: 'device_limit_reached',
            message: `An account may have at most ${MAX_ACTIVE_DEVICES} active devices`,
          },
        },
      );
    }

    const user = await this.pairingRepo.findUserWithPrimaryUsername(claimed.user_id);
    if (!user) {
      throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);
    }

    const deviceId = await this.pairingRepo.upsertClaimedDevice({
      userId: user.id,
      installationId: params.installationId,
      nowSec: now,
      identityPublicKey: params.identityPublicKey,
      sessionDeviceHash: params.sessionDeviceHash,
    });
    if (deviceId == null) {
      throw new AppError('DEVICE_REGISTER_FAILED', 'Failed to register paired device', 500);
    }

    const jti = generateId();
    const token = await signJWT(
      { sub: user.id, username: user.username, jti },
      this.config.jwtSecret,
      604800,
    );

    await this.sessionCreator.createSession({
      userId: user.id,
      jti,
      deviceId,
      sessionDeviceHash: params.sessionDeviceHash,
      isPaired: true,
    });

    return {
      token,
      user: {
        id: user.id,
        username: user.username,
        email: user.email,
        emailVerified: Boolean(user.email && user.email.trim().length > 0),
        createdAt: user.created_at,
      },
      deviceId,
      encryptedKeyBundle: claimed.encrypted_key_bundle,
    };
  }

  async createSession(
    userId: string,
    initiatorDeviceId: number,
    initiatorEphemeralPublic: string,
  ) {
    if (!validatePublicKey(initiatorEphemeralPublic)) {
      throw new AppError('INVALID_PUBLIC_KEY', 'Invalid pairing public key', 400);
    }
    const now = this.clock.nowSeconds();
    const id = generateId();
    const expiresAt = now + 180;
    const ok = await this.pairingRepo.insertPairingSession({
      id,
      userId,
      initiatorDeviceId,
      initiatorEphemeralPublic,
      nowSec: now,
      expiresAt,
    });
    if (!ok) {
      throw new AppError(
        'TOO_MANY_SESSIONS',
        'Too many active pairing sessions. Finish or wait for an existing session to expire.',
        429,
      );
    }
    return { sessionId: id, initiatorEphemeralPublic, expiresAt };
  }

  async joinSession(params: {
    id: string;
    userId: string;
    installationId: string;
    identityPublicKey: string;
    joinedEphemeralPublic: string;
    nonce: string;
    ciphertext: string;
    mac: string;
  }) {
    if (
      !validatePublicKey(params.identityPublicKey) ||
      !validatePublicKey(params.joinedEphemeralPublic) ||
      validateKeyEnvelope({
        ephemeralPublicKey: params.joinedEphemeralPublic,
        nonce: params.nonce,
        ciphertext: params.ciphertext,
        mac: params.mac,
      })
    ) {
      throw new AppError('INVALID_PAIRING_PAYLOAD', 'Invalid encrypted pairing payload', 400);
    }

    const now = this.clock.nowSeconds();
    const session = await this.pairingRepo.findPendingPairingSession(params.id, params.userId, now);
    if (!session) {
      throw new AppError('SESSION_NOT_FOUND', 'Pairing session not found or expired', 404);
    }

    const exists = await this.pairingRepo.installationExists(params.userId, params.installationId);
    if (exists) {
      throw new AppError('INSTALLATION_EXISTS', 'Installation is already registered', 409);
    }

    const ok = await this.pairingRepo.joinPairingSession({
      ...params,
      nowSec: now,
    });
    if (!ok) {
      throw new AppError('SESSION_EXPIRED', 'Pairing session was already used or expired', 409);
    }
    return { joined: true, sessionId: params.id };
  }

  async getSessionStatus(id: string, userId: string) {
    const now = this.clock.nowSeconds();
    const session = await this.pairingRepo.findPairingSession(id, userId);
    if (!session) {
      throw new AppError('SESSION_NOT_FOUND', 'Pairing session not found', 404);
    }
    if (
      session.status !== 'approved' &&
      session.status !== 'cancelled' &&
      session.expires_at <= now
    ) {
      await this.pairingRepo.expirePairingSession(id, now);
      return { sessionId: id, status: 'expired' };
    }
    return {
      sessionId: id,
      status: session.status,
      expiresAt: session.expires_at,
      joinedInstallationId: session.joined_installation_id,
      joinedIdentityPublic: session.joined_identity_public,
      joinedEphemeralPublic: session.joined_ephemeral_public,
      joinedNonce: session.joined_nonce,
      joinedCiphertext: session.joined_ciphertext,
      joinedMac: session.joined_mac,
      deviceId: session.approved_device_id,
    };
  }

  async approveSession(id: string, userId: string, initiatorDeviceId: number) {
    const now = this.clock.nowSeconds();
    const session = await this.pairingRepo.findPairingSession(id, userId);
    if (!session || session.initiator_device_id !== initiatorDeviceId || session.expires_at <= now) {
      throw new AppError('SESSION_NOT_FOUND', 'Pairing session not found or expired', 404);
    }
    if (session.status === 'approved') {
      throw new AppError('ALREADY_APPROVED', 'Pairing session already approved', 409);
    }
    if (session.status !== 'joined') {
      throw new AppError('NOT_JOINED', 'Pairing session is not awaiting approval', 409);
    }
    if (!session.joined_installation_id || !session.joined_identity_public) {
      throw new AppError('INCOMPLETE_PAYLOAD', 'Pairing payload is incomplete', 409);
    }

    const exists = await this.pairingRepo.installationExists(
      userId,
      session.joined_installation_id,
    );
    if (exists) {
      throw new AppError('INSTALLATION_EXISTS', 'Installation is already registered', 409);
    }

    const approvedDeviceId = await this.pairingRepo.approvePairingSession({
      id,
      userId,
      joinedInstallation: session.joined_installation_id,
      joinedIdentityPublic: session.joined_identity_public,
      nowSec: now,
      maxDevices: MAX_ACTIVE_DEVICES,
    });
    if (approvedDeviceId == null) {
      throw new AppError(
        'APPROVE_FAILED',
        'Device limit reached or pairing already completed',
        409,
      );
    }
    return { approved: true, deviceId: approvedDeviceId };
  }

  async cancelSession(id: string, userId: string, initiatorDeviceId: number) {
    const ok = await this.pairingRepo.cancelPairingSession(id, userId, initiatorDeviceId);
    if (!ok) {
      throw new AppError('SESSION_NOT_FOUND', 'Pairing session not found', 404);
    }
    return { cancelled: true };
  }

  async initCompanion(params: {
    installationId: string;
    identityPublicKey: string;
    ephemeralPublicKey: string;
    deviceName?: string;
    platform?: string;
  }) {
    if (
      !validatePublicKey(params.identityPublicKey) ||
      !validatePublicKey(params.ephemeralPublicKey)
    ) {
      throw new AppError('INVALID_COMPANION_REQUEST', 'Invalid companion pairing request', 400);
    }
    const now = this.clock.nowSeconds();
    const expiresAt = now + 180;
    const id = generateId();
    const manualCode = generateManualCode();

    await this.pairingRepo.insertCompanionRequest({
      id,
      manualCode,
      installationId: params.installationId,
      identityPublicKey: params.identityPublicKey,
      ephemeralPublicKey: params.ephemeralPublicKey,
      deviceName: params.deviceName?.trim() || null,
      platform: params.platform ?? null,
      nowSec: now,
      expiresAt,
    });
    return { sessionId: id, manualCode, expiresAt };
  }

  async previewCompanion(sessionId: string | null, manualCode: string | null) {
    if (!sessionId && !manualCode) {
      throw new AppError('MISSING_KEY', 'sessionId or manualCode is required', 400);
    }
    const row = await this.pairingRepo.findPendingCompanionRequest({
      nowSec: this.clock.nowSeconds(),
      sessionId,
      manualCode,
    });
    if (!row) {
      throw new AppError('REQUEST_NOT_FOUND', 'Pairing request not found or expired', 404);
    }
    return {
      sessionId: row.id,
      manualCode: row.manual_code,
      installationId: row.installation_id,
      identityPublicKey: row.identity_public_key,
      ephemeralPublicKey: row.ephemeral_public_key,
      deviceName: row.device_name,
      platform: row.platform,
      expiresAt: row.expires_at,
    };
  }

  async approveCompanion(params: {
    id: string;
    userId: string;
    approverDeviceId: number;
    approverEphemeralPublic: string;
    encryptedSessionNonce: string;
    encryptedSessionCiphertext: string;
    encryptedSessionMac: string;
    companionIdentityPublicKey?: string;
  }) {
    if (
      !validatePublicKey(params.approverEphemeralPublic) ||
      (params.companionIdentityPublicKey !== undefined &&
        !validatePublicKey(params.companionIdentityPublicKey))
    ) {
      throw new AppError('INVALID_COMPANION_APPROVAL', 'Invalid companion approval payload', 400);
    }

    const now = this.clock.nowSeconds();
    const pending = await this.pairingRepo.findPendingCompanionById(params.id, now);
    if (!pending) {
      throw new AppError('REQUEST_NOT_FOUND', 'Pairing request not found or expired', 404);
    }

    const activeCount = await this.pairingRepo.countActiveOrPendingDevices(params.userId);
    if (activeCount >= MAX_ACTIVE_DEVICES) {
      throw new AppError(
        'device_limit_reached',
        `An account may have at most ${MAX_ACTIVE_DEVICES} active devices`,
        409,
        {
          legacyBody: {
            error: 'device_limit_reached',
            message: `An account may have at most ${MAX_ACTIVE_DEVICES} active devices`,
            limit: MAX_ACTIVE_DEVICES,
          },
        },
      );
    }

    const companionIdentityPublicKey =
      params.companionIdentityPublicKey ?? pending.identity_public_key;

    const deviceId = await this.pairingRepo.upsertCompanionDevice({
      userId: params.userId,
      installationId: pending.installation_id,
      deviceName: pending.device_name,
      platform: pending.platform,
      nowSec: now,
      identityPublicKey: companionIdentityPublicKey,
    });
    if (deviceId == null) {
      throw new AppError('DEVICE_CREATE_FAILED', 'Failed to create companion device session', 500);
    }

    const userRow = await this.pairingRepo.findUserWithPrimaryUsername(params.userId);
    if (!userRow) {
      throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);
    }

    const jti = generateId();
    const companionToken = await signJWT(
      { sub: params.userId, username: userRow.username, jti },
      this.config.jwtSecret,
      SESSION_TTL_SECONDS,
    );

    await this.sessionCreator.createSession({
      userId: params.userId,
      jti,
      deviceId,
      sessionDeviceHash: `companion:${pending.installation_id}`,
      isPaired: true,
      role: 'companion',
      deviceName: pending.device_name,
      platform: pending.platform,
    });

    await this.pairingRepo.markCompanionApproved({
      id: params.id,
      userId: params.userId,
      approverDeviceId: params.approverDeviceId,
      approverEphemeralPublic: params.approverEphemeralPublic,
      approvedDeviceId: deviceId,
      encryptedSessionNonce: params.encryptedSessionNonce,
      encryptedSessionCiphertext: params.encryptedSessionCiphertext,
      encryptedSessionMac: params.encryptedSessionMac,
      nowSec: now,
    });

    return {
      approved: true,
      deviceId,
      companionToken,
      companionIdentityPublicKey,
    };
  }

  async getCompanionStatus(id: string) {
    const now = this.clock.nowSeconds();
    const row = await this.pairingRepo.findCompanionById(id);
    if (!row) {
      throw new AppError('REQUEST_NOT_FOUND', 'Pairing request not found', 404);
    }
    if (row.status === 'pending' && row.expires_at <= now) {
      await this.pairingRepo.expireCompanionRequest(id);
      return { sessionId: id, status: 'expired' };
    }
    return {
      sessionId: id,
      status: row.status,
      expiresAt: row.expires_at,
      deviceId: row.approved_device_id,
      hasHistory: Boolean(row.history_r2_key),
      approverEphemeralPublic: row.approver_ephemeral_public,
      encryptedSessionNonce: row.encrypted_session_nonce,
      encryptedSessionCiphertext: row.encrypted_session_ciphertext,
      encryptedSessionMac: row.encrypted_session_mac,
    };
  }

  async claimCompanion(id: string) {
    const claimed = await this.pairingRepo.claimCompanionRequest(id, this.clock.nowSeconds());
    if (!claimed) {
      throw new AppError(
        'NOT_APPROVED',
        'Pairing request not approved or already claimed',
        409,
      );
    }
    return {
      claimed: true,
      deviceId: claimed.approved_device_id,
      hasHistory: Boolean(claimed.history_r2_key),
    };
  }

  async uploadCompanionHistory(id: string, userId: string, bytes: Uint8Array) {
    const row = await this.pairingRepo.findCompanionHistoryRow(id);
    if (!row || row.user_id !== userId || (row.status !== 'approved' && row.status !== 'claimed')) {
      throw new AppError('NOT_AUTHORIZED', 'Pairing request not found or not authorized', 404);
    }
    if (bytes.byteLength === 0 || bytes.byteLength > MAX_HISTORY_TRANSFER_BYTES) {
      throw new AppError('INVALID_BUNDLE_SIZE', 'Invalid history transfer bundle size', 400);
    }

    const r2Key = `transfers/${id}.bin`;
    await this.storage.put(r2Key, bytes, {
      httpMetadata: { contentType: 'application/octet-stream' },
    });
    await this.pairingRepo.setCompanionHistoryKey(id, r2Key, this.clock.nowSeconds());
    return { uploaded: true, size: bytes.byteLength };
  }

  async downloadCompanionHistory(id: string): Promise<ArrayBuffer> {
    const row = await this.pairingRepo.findCompanionHistoryRow(id);
    if (!row || !row.history_r2_key || (row.status !== 'approved' && row.status !== 'claimed')) {
      throw new AppError('HISTORY_NOT_FOUND', 'History transfer not found', 404);
    }
    const obj = await this.storage.get(row.history_r2_key);
    if (!obj) {
      throw new AppError('HISTORY_EXPIRED', 'History transfer bundle expired', 404);
    }
    const body = await obj.arrayBuffer();
    await this.storage.delete(row.history_r2_key).catch(() => {});
    await this.pairingRepo.clearCompanionHistoryKey(id);
    return body;
  }
}
