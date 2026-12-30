import type {
  CompanionPairingRequestRow,
  PairingSessionRow,
  PairingTokenRow,
} from '../../types.js';

export interface PairingRepository {
  insertPairingToken(params: {
    id: string;
    userId: string;
    initiatorDeviceId: number;
    manualCode: string;
    encryptedKeyBundle: string;
    nowSec: number;
    expiresAt: number;
  }): Promise<boolean>;
  claimPairingToken(
    nowSec: number,
    pairingId: string | null,
    normalizedCode: string | null,
  ): Promise<PairingTokenRow | null>;
  countActiveOrPendingDevices(userId: string): Promise<number>;
  findUserWithPrimaryUsername(userId: string): Promise<{
    id: string;
    username: string;
    email: string | null;
    created_at: number;
  } | null>;
  upsertClaimedDevice(params: {
    userId: string;
    installationId: string;
    nowSec: number;
    identityPublicKey: string;
    sessionDeviceHash: string;
  }): Promise<number | null>;
  insertPairingSession(params: {
    id: string;
    userId: string;
    initiatorDeviceId: number;
    initiatorEphemeralPublic: string;
    nowSec: number;
    expiresAt: number;
  }): Promise<boolean>;
  findPendingPairingSession(
    id: string,
    userId: string,
    nowSec: number,
  ): Promise<PairingSessionRow | null>;
  installationExists(userId: string, installationId: string): Promise<boolean>;
  joinPairingSession(params: {
    id: string;
    userId: string;
    installationId: string;
    identityPublicKey: string;
    joinedEphemeralPublic: string;
    nonce: string;
    ciphertext: string;
    mac: string;
    nowSec: number;
  }): Promise<boolean>;
  findPairingSession(id: string, userId: string): Promise<PairingSessionRow | null>;
  expirePairingSession(id: string, nowSec: number): Promise<void>;
  approvePairingSession(params: {
    id: string;
    userId: string;
    joinedInstallation: string;
    joinedIdentityPublic: string;
    nowSec: number;
    maxDevices: number;
  }): Promise<number | null>;
  cancelPairingSession(id: string, userId: string, initiatorDeviceId: number): Promise<boolean>;
  insertCompanionRequest(params: {
    id: string;
    manualCode: string;
    installationId: string;
    identityPublicKey: string;
    ephemeralPublicKey: string;
    deviceName: string | null;
    platform: string | null;
    nowSec: number;
    expiresAt: number;
  }): Promise<void>;
  findPendingCompanionRequest(params: {
    nowSec: number;
    sessionId: string | null;
    manualCode: string | null;
  }): Promise<CompanionPairingRequestRow | null>;
  findPendingCompanionById(id: string, nowSec: number): Promise<CompanionPairingRequestRow | null>;
  upsertCompanionDevice(params: {
    userId: string;
    installationId: string;
    deviceName: string | null;
    platform: string | null;
    nowSec: number;
    identityPublicKey: string;
  }): Promise<number | null>;
  markCompanionApproved(params: {
    id: string;
    userId: string;
    approverDeviceId: number;
    approverEphemeralPublic: string;
    approvedDeviceId: number;
    encryptedSessionNonce: string;
    encryptedSessionCiphertext: string;
    encryptedSessionMac: string;
    nowSec: number;
  }): Promise<void>;
  findCompanionById(id: string): Promise<CompanionPairingRequestRow | null>;
  expireCompanionRequest(id: string): Promise<void>;
  claimCompanionRequest(
    id: string,
    nowSec: number,
  ): Promise<{ id: string; approved_device_id: number | null; history_r2_key: string | null } | null>;
  findCompanionHistoryRow(id: string): Promise<{
    id: string;
    user_id: string | null;
    status: string;
    history_r2_key: string | null;
  } | null>;
  setCompanionHistoryKey(id: string, r2Key: string, nowSec: number): Promise<void>;
  clearCompanionHistoryKey(id: string): Promise<void>;
}
