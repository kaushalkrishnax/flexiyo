import type { DeviceStatus } from '../../types.js';

export const MAX_ACTIVE_DEVICES = 5;

export interface DeviceRecord {
  id: number;
  userId: string;
  installationId: string;
  jti: string | null;
  status: DeviceStatus;
  role: 'primary' | 'companion';
  deviceName: string | null;
  platform: string | null;
  createdAt: number;
  lastSeenAt: number | null;
  revokedAt: number | null;
  identityPublicKey: string | null;
  sessionDeviceHash: string | null;
}

export interface DeviceDto {
  deviceId: number;
  installationId: string;
  status: DeviceStatus;
  role: 'primary' | 'companion';
  deviceName: string | null;
  platform: string | null;
  identityPublicKey: string | null;
  createdAt: number;
  lastSeenAt: number;
  revokedAt: number | null;
  revalidationRequired: boolean;
  encryptionVersion: 2;
}

export function toDeviceDto(d: DeviceRecord): DeviceDto {
  return {
    deviceId: d.id,
    installationId: d.installationId,
    status: d.status,
    role: d.role,
    deviceName: d.deviceName,
    platform: d.platform,
    identityPublicKey: d.identityPublicKey,
    createdAt: d.createdAt,
    lastSeenAt: d.lastSeenAt ?? d.createdAt,
    revokedAt: d.revokedAt,
    revalidationRequired: false,
    encryptionVersion: 2,
  };
}
