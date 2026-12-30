import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import type { RealtimePort } from '../../ports/realtime.port.js';
import { validatePublicKey } from '../keys/keys.validation.js';
import type { DevicesRepository } from './devices.repository.interface.js';
import { MAX_ACTIVE_DEVICES, toDeviceDto, type DeviceDto } from './devices.types.js';

export class DevicesService {
  constructor(
    private readonly devicesRepo: DevicesRepository,
    private readonly realtime: RealtimePort,
    private readonly clock: Clock,
  ) {}

  async listDevices(userId: string): Promise<{ devices: DeviceDto[] }> {
    const rows = await this.devicesRepo.listActiveForUser(userId);
    return { devices: rows.map(toDeviceDto) };
  }

  async registerV2Device(params: {
    userId: string;
    jti: string;
    installationId: unknown;
    sessionDeviceHash: unknown;
    identityPublicKey: unknown;
  }): Promise<{ status: 200 | 201; body: { deviceId: number; status: string; encryptionVersion: 2 } }> {
    const sessionDeviceHash =
      typeof params.sessionDeviceHash === 'string' && params.sessionDeviceHash.trim().length > 0
        ? params.sessionDeviceHash.trim()
        : null;
    const identityPublicKey = validatePublicKey(params.identityPublicKey);
    if (
      typeof params.installationId !== 'string' ||
      params.installationId.length < 1 ||
      params.installationId.length > 128 ||
      !identityPublicKey
    ) {
      throw new AppError('INVALID_DEVICE', 'Invalid installation or identity key', 400);
    }

    const existing = await this.devicesRepo.findByInstallation(
      params.userId,
      params.installationId,
    );
    const pendingKey = `pending:${params.jti}`;
    if (existing) {
      if (existing.status === 'active' && existing.identityPublicKey === identityPublicKey) {
        await this.devicesRepo.touchAndClearPending(
          existing.id,
          params.userId,
          params.jti,
          pendingKey,
        );
        return {
          status: 200,
          body: { deviceId: existing.id, status: existing.status, encryptionVersion: 2 },
        };
      }
      if (existing.status === 'logged_out') {
        const reactivatedId = await this.devicesRepo.reactivateLoggedOut({
          deviceId: existing.id,
          userId: params.userId,
          jti: params.jti,
          identityPublicKey,
          sessionDeviceHash,
          pendingKey,
        });
        if (reactivatedId != null) {
          return {
            status: 200,
            body: { deviceId: reactivatedId, status: 'active', encryptionVersion: 2 },
          };
        }
        throw new AppError(
          'pairing_required',
          'An existing active device must approve this installation.',
          409,
          {
            legacyBody: {
              error: 'pairing_required',
              message: 'An existing active device must approve this installation.',
            },
          },
        );
      }
      throw new AppError('installation_already_registered', 'installation_already_registered', 409);
    }

    const claimedId = await this.devicesRepo.claimPendingPlaceholder({
      userId: params.userId,
      pendingKey,
      installationId: params.installationId,
      identityPublicKey,
      sessionDeviceHash,
    });
    if (claimedId != null) {
      await this.devicesRepo.markUserChatsForRotation(params.userId);
      return {
        status: 201,
        body: { deviceId: claimedId, status: 'active', encryptionVersion: 2 },
      };
    }

    const insertedId = await this.devicesRepo.insertFirstActiveDevice({
      userId: params.userId,
      installationId: params.installationId,
      jti: params.jti,
      createdAt: this.clock.nowSeconds(),
      identityPublicKey,
      sessionDeviceHash,
    });
    if (insertedId == null) {
      throw new AppError(
        'pairing_required',
        'An existing active device must approve this installation.',
        409,
        {
          legacyBody: {
            error: 'pairing_required',
            message: 'An existing active device must approve this installation.',
          },
        },
      );
    }
    await this.devicesRepo.markUserChatsForRotation(params.userId);
    return {
      status: 201,
      body: { deviceId: insertedId, status: 'active', encryptionVersion: 2 },
    };
  }

  async getIdentityKeys(callerUserId: string, targetIdentifier: string) {
    const targetUserId = await this.devicesRepo.resolveTargetUserId(targetIdentifier);
    const blocked = await this.devicesRepo.isBlockedEitherWay(targetUserId, callerUserId);
    if (blocked) {
      throw new AppError('BLOCKED', 'Cannot retrieve device keys for this account', 403);
    }
    const devices = await this.devicesRepo.listIdentityKeys(targetUserId);
    return { userId: targetUserId, devices };
  }

  private async disconnectDevicesInRooms(
    userId: string,
    deviceIds: number[],
    roomIds?: string[],
  ): Promise<void> {
    if (deviceIds.length === 0) return;
    const rooms = roomIds ?? (await this.devicesRepo.findRoomIdsForUser(userId));
    if (rooms.length === 0) return;
    await Promise.all(
      rooms.flatMap((roomId) =>
        deviceIds.map((deviceId) =>
          this.realtime.disconnectDevice(roomId, userId, deviceId).catch(() => {}),
        ),
      ),
    );
  }

  private async findOwnDeviceOrThrow(userId: string, rawId: string) {
    const deviceId = Number.parseInt(rawId, 10);
    if (!Number.isInteger(deviceId)) {
      throw new AppError('DEVICE_NOT_FOUND', 'Device not found', 404);
    }
    const device = await this.devicesRepo.findOwnDevice(userId, deviceId);
    if (!device) {
      throw new AppError('DEVICE_NOT_FOUND', 'Device not found', 404);
    }
    return device;
  }

  async disableDevice(userId: string, rawId: string): Promise<DeviceDto> {
    const device = await this.findOwnDeviceOrThrow(userId, rawId);
    if (device.status === 'disabled') return toDeviceDto(device);

    const roomIds = await this.devicesRepo.revokeDeviceEnvelopesAndListRooms(userId, device.id);
    await this.disconnectDevicesInRooms(userId, [device.id], roomIds);
    await this.devicesRepo.setDeviceStatus(device.id, 'disabled');
    const updated = await this.devicesRepo.findOwnDevice(userId, device.id);
    return toDeviceDto(updated!);
  }

  async enableDevice(userId: string, rawId: string): Promise<DeviceDto> {
    const device = await this.findOwnDeviceOrThrow(userId, rawId);
    const enabled = await this.devicesRepo.enableDeviceIfUnderLimit(
      userId,
      device.id,
      MAX_ACTIVE_DEVICES,
    );
    if (!enabled) {
      if (device.status === 'active') return toDeviceDto(device);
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
    const updated = await this.devicesRepo.findOwnDevice(userId, device.id);
    return toDeviceDto(updated!);
  }

  async revokeDevice(params: {
    userId: string;
    rawId: string;
    revokeAll: boolean;
    initiatingDeviceId: number | null;
  }) {
    const device = await this.findOwnDeviceOrThrow(params.userId, params.rawId);
    const keepDeviceId =
      !params.revokeAll &&
      params.initiatingDeviceId != null &&
      params.initiatingDeviceId !== device.id
        ? params.initiatingDeviceId
        : null;

    const nowSec = this.clock.nowSeconds();
    const roomIds = await this.devicesRepo.revokeDeviceEnvelopesAndListRooms(
      params.userId,
      device.id,
    );
    await this.disconnectDevicesInRooms(params.userId, [device.id], roomIds);
    await this.devicesRepo.deleteDeviceRecord({
      userId: params.userId,
      deviceId: device.id,
      jti: device.jti,
      expiresAt: nowSec + 30 * 86_400,
    });

    let promotedPrimaryId: number | null = null;
    if (params.revokeAll) {
      const otherDeviceIds = await this.devicesRepo.disableOtherDevices(
        params.userId,
        keepDeviceId,
        nowSec,
      );
      await this.devicesRepo.revokeMatchingSessions(
        params.userId,
        keepDeviceId != null ? { excludeDeviceId: keepDeviceId } : {},
        nowSec,
      );
      await this.disconnectDevicesInRooms(params.userId, otherDeviceIds);
    } else if (device.role === 'primary') {
      promotedPrimaryId = await this.devicesRepo.promoteOldestActiveToPrimary(params.userId);
    }

    return {
      revoked: true,
      deviceId: device.id,
      rotationRequired: true,
      initiatingDeviceId: keepDeviceId,
      promotedPrimaryId,
    };
  }

  async transferPrimary(params: {
    userId: string;
    rawTargetId: string;
    initiatorDeviceId: number | null;
    initiatorRole: string | null;
  }) {
    if (params.initiatorDeviceId == null || params.initiatorRole !== 'primary') {
      throw new AppError(
        'FORBIDDEN',
        'Only the primary device can transfer primary status',
        403,
      );
    }
    const deviceId = Number.parseInt(params.rawTargetId, 10);
    const target = Number.isInteger(deviceId)
      ? await this.devicesRepo.findOwnDevice(params.userId, deviceId)
      : null;
    if (!target || target.status !== 'active') {
      throw new AppError('DEVICE_NOT_FOUND', 'Target active device not found', 404);
    }
    if (target.id === params.initiatorDeviceId) {
      return toDeviceDto(target);
    }
    await this.devicesRepo.transferPrimary(params.userId, target.id);
    const updated = await this.devicesRepo.findOwnDevice(params.userId, target.id);
    return { transferred: true, device: toDeviceDto(updated!) };
  }

  async createSession(params: {
    userId: string;
    jti: string;
    deviceId?: number | null;
    sessionDeviceHash: string;
    isPaired?: boolean;
    role?: 'primary' | 'companion';
    deviceName?: string | null;
    platform?: string | null;
  }): Promise<void> {
    await this.devicesRepo.createSession({
      ...params,
      nowSec: this.clock.nowSeconds(),
    });
  }

  async revokeAllSessionsForUser(userId: string): Promise<void> {
    await this.devicesRepo.revokeMatchingSessions(userId, {}, this.clock.nowSeconds());
  }

  async enforceSingleSessionOnLogin(params: {
    userId: string;
    newJti: string;
    sessionDeviceHash?: string | null;
  }): Promise<void> {
    const trimmed = params.sessionDeviceHash?.trim();
    const hash = trimmed || `legacy:${params.newJti}`;
    const nowSec = this.clock.nowSeconds();

    if (trimmed) {
      const staleIds = await this.devicesRepo.listActiveDeviceIds(params.userId, trimmed);
      await this.devicesRepo.revokeMatchingSessions(
        params.userId,
        { sessionDeviceHash: trimmed },
        nowSec,
      );
      if (staleIds.length > 0) {
        await this.disconnectDevicesInRooms(params.userId, staleIds);
      }
    }

    const priorIds = await this.devicesRepo.listActiveDeviceIds(params.userId);
    await this.devicesRepo.revokeMatchingSessions(
      params.userId,
      { excludeJti: params.newJti },
      nowSec,
    );
    if (priorIds.length > 0) {
      await this.disconnectDevicesInRooms(params.userId, priorIds);
    }

    await this.devicesRepo.createSession({
      userId: params.userId,
      jti: params.newJti,
      sessionDeviceHash: hash,
      nowSec,
    });
  }
}
