import type { DeviceStatus } from '../../types.js';

export const MAX_ACTIVE_SESSIONS = 5;

export interface DeviceRecord {
  id: number;
  userId: string;
  installationId: string;
  jti: string | null;
  status: DeviceStatus;
  deviceName: string | null;
  platform: string | null;
  createdAt: number;
  lastSeenAt: number | null;
  revokedAt: number | null;
}

export interface DeviceDto {
  sessionId: number;
  installationId: string;
  status: DeviceStatus;
  deviceName: string | null;
  platform: string | null;
  createdAt: number;
  lastSeenAt: number;
}

export function toDeviceDto(session: DeviceRecord): DeviceDto {
  return {
    sessionId: session.id,
    installationId: session.installationId,
    status: session.status,
    deviceName: session.deviceName,
    platform: session.platform,
    createdAt: session.createdAt,
    lastSeenAt: session.lastSeenAt ?? session.createdAt,
  };
}
