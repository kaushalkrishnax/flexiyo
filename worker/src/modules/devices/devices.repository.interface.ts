import type { DeviceRecord } from './devices.types.js';

export interface DevicesRepository {
  listActiveForUser(userId: string): Promise<DeviceRecord[]>;
  findByInstallation(
    userId: string,
    installationId: string,
  ): Promise<{ id: number; status: string; jti: string | null } | null>;
  resolveTargetUserId(identifier: string): Promise<string>;
  isBlockedEitherWay(userAId: string, userBId: string): Promise<boolean>;
  listIdentityKeys(
    targetUserId: string,
  ): Promise<Array<{
    recipientUserId: string;
    vaultId: string;
    identityPublicKey: string;
  }>>;
  findOwnDevice(userId: string, sessionId: number): Promise<DeviceRecord | null>;
  findSessionIdByJti(userId: string, jti: string): Promise<number | null>;
  revokeMatchingSessions(
    userId: string,
    filter: {
      excludeJti?: string;
      installationId?: string;
      jti?: string;
      sessionId?: number;
    },
    nowSec: number,
  ): Promise<number>;
  findRoomIdsForUser(userId: string): Promise<string[]>;
  createSession(params: {
    userId: string;
    jti: string;
    installationId: string;
    deviceName?: string;
    platform?: string;
    maxActiveSessions: number;
    nowSec: number;
  }): Promise<number | null>;
  createSessionReplacing(params: {
    userId: string;
    jti: string;
    installationId: string;
    deviceName?: string;
    platform?: string;
    replaceSessionId: number;
    maxActiveSessions: number;
    nowSec: number;
  }): Promise<number | null>;
  listActiveDeviceIds(userId: string): Promise<number[]>;
}
