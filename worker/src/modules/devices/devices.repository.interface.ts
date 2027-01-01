import type { DeviceRecord } from './devices.types.js';

export interface DevicesRepository {
  listActiveForUser(userId: string): Promise<DeviceRecord[]>;
  findByInstallation(
    userId: string,
    installationId: string,
  ): Promise<{ id: number; status: string; identityPublicKey: string | null } | null>;
  touchAndClearPending(deviceId: number, userId: string, jti: string, pendingKey: string): Promise<void>;
  reactivateLoggedOut(params: {
    deviceId: number;
    userId: string;
    jti: string;
    identityPublicKey: string;
    sessionDeviceHash: string | null;
    pendingKey: string;
  }): Promise<number | null>;
  claimPendingPlaceholder(params: {
    userId: string;
    pendingKey: string;
    installationId: string;
    identityPublicKey: string;
    sessionDeviceHash: string | null;
  }): Promise<number | null>;
  insertFirstActiveDevice(params: {
    userId: string;
    installationId: string;
    jti: string;
    createdAt: number;
    identityPublicKey: string;
    sessionDeviceHash: string | null;
  }): Promise<number | null>;
  resolveTargetUserId(identifier: string): Promise<string>;
  isBlockedEitherWay(userAId: string, userBId: string): Promise<boolean>;
  listIdentityKeys(
    targetUserId: string,
  ): Promise<Array<{
    deviceId?: number;
    installationId?: string;
    recipientUserId?: string;
    vaultId?: string;
    identityPublicKey: string;
    legacy?: boolean;
  }>>;
  findOwnDevice(userId: string, deviceId: number): Promise<DeviceRecord | null>;
  revokeDeviceEnvelopesAndListRooms(userId: string, deviceId: number): Promise<string[]>;
  setDeviceStatus(deviceId: number, status: 'disabled'): Promise<void>;
  enableDeviceIfUnderLimit(userId: string, deviceId: number, maxDevices: number): Promise<boolean>;
  deleteDeviceRecord(params: {
    userId: string;
    deviceId: number;
    jti: string | null;
    expiresAt: number;
  }): Promise<void>;
  disableOtherDevices(userId: string, keepDeviceId: number | null, nowSec: number): Promise<number[]>;
  revokeMatchingSessions(
    userId: string,
    filter: { excludeDeviceId?: number; excludeJti?: string; sessionDeviceHash?: string },
    nowSec: number,
  ): Promise<number>;
  findRoomIdsForUser(userId: string): Promise<string[]>;
  promoteOldestActiveToPrimary(userId: string): Promise<number | null>;
  transferPrimary(userId: string, targetDeviceId: number): Promise<void>;
  createSession(params: {
    userId: string;
    jti: string;
    deviceId?: number | null;
    sessionDeviceHash: string;
    isPaired?: boolean;
    role?: 'primary' | 'companion';
    deviceName?: string | null;
    platform?: string | null;
    nowSec: number;
  }): Promise<void>;
  listActiveDeviceIds(userId: string, sessionDeviceHash?: string): Promise<number[]>;
}
