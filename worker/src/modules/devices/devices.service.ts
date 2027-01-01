import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import type { RealtimePort } from '../../ports/realtime.port.js';
import type { DevicesRepository } from './devices.repository.interface.js';
import {
  MAX_ACTIVE_SESSIONS,
  toDeviceDto,
  type DeviceDto,
  type DeviceRecord,
} from './devices.types.js';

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

  async getIdentityKeys(callerUserId: string, targetIdentifier: string) {
    const targetUserId = await this.devicesRepo.resolveTargetUserId(targetIdentifier);
    if (await this.devicesRepo.isBlockedEitherWay(targetUserId, callerUserId)) {
      throw new AppError('BLOCKED', 'Cannot retrieve identity keys for this account', 403);
    }
    const identities = await this.devicesRepo.listIdentityKeys(targetUserId);
    return { userId: targetUserId, devices: identities };
  }

  private async disconnectSessions(userId: string, sessionIds: number[]): Promise<void> {
    if (sessionIds.length === 0) return;
    const roomIds = await this.devicesRepo.findRoomIdsForUser(userId);
    if (roomIds.length === 0) return;
    await Promise.all(
      roomIds.flatMap((roomId) =>
        sessionIds.map((sessionId) =>
          this.realtime.disconnectDevice(roomId, userId, sessionId).catch(() => {}),
        ),
      ),
    );
  }

  async revokeSession(userId: string, rawId: string) {
    const sessionId = Number.parseInt(rawId, 10);
    if (!Number.isInteger(sessionId)) {
      throw new AppError('SESSION_NOT_FOUND', 'Login session not found', 404);
    }
    const session = await this.devicesRepo.findOwnDevice(userId, sessionId);
    if (!session) {
      throw new AppError('SESSION_NOT_FOUND', 'Login session not found', 404);
    }
    await this.devicesRepo.revokeMatchingSessions(
      userId,
      { sessionId },
      this.clock.nowSeconds(),
    );
    await this.disconnectSessions(userId, [sessionId]);
    return { revoked: true, sessionId };
  }

  async revokeOtherSessions(userId: string, currentJti: string) {
    const sessions = await this.devicesRepo.listActiveForUser(userId);
    const revokedIds = sessions
      .filter((session) => session.jti !== currentJti)
      .map((session) => session.id);
    await this.devicesRepo.revokeMatchingSessions(
      userId,
      { excludeJti: currentJti },
      this.clock.nowSeconds(),
    );
    await this.disconnectSessions(userId, revokedIds);
    return { revoked: revokedIds.length };
  }

  async createSession(params: {
    userId: string;
    jti: string;
    installationId: string;
    deviceName?: string;
    platform?: string;
    replaceSessionId?: number;
  }): Promise<number> {
    const nowSec = this.clock.nowSeconds();
    const existing = await this.devicesRepo.findByInstallation(
      params.userId,
      params.installationId,
    );
    if (existing?.jti && existing.status !== 'logged_out') {
      await this.devicesRepo.revokeMatchingSessions(
        params.userId,
        { installationId: params.installationId },
        nowSec,
      );
      await this.disconnectSessions(params.userId, [existing.id]);
    }

    if (params.replaceSessionId != null && params.replaceSessionId !== existing?.id) {
      const replacement = await this.devicesRepo.findOwnDevice(
        params.userId,
        params.replaceSessionId,
      );
      if (
        replacement?.status === 'active' &&
        replacement.revokedAt === null &&
        replacement.installationId !== params.installationId
      ) {
        const sessionId = await this.devicesRepo.createSessionReplacing({
          ...params,
          replaceSessionId: replacement.id,
          maxActiveSessions: MAX_ACTIVE_SESSIONS,
          nowSec,
        });
        if (sessionId != null) {
          await this.disconnectSessions(params.userId, [replacement.id]);
          return sessionId;
        }
      }
    }

    const sessionId = await this.devicesRepo.createSession({
      ...params,
      maxActiveSessions: MAX_ACTIVE_SESSIONS,
      nowSec,
    });
    if (sessionId == null) {
      throw this.sessionLimitError(await this.devicesRepo.listActiveForUser(params.userId));
    }
    return sessionId;
  }

  async enforceSingleSessionOnLogin(params: {
    userId: string;
    newJti: string;
    installationId: string;
    deviceName?: string;
    platform?: string;
    replaceSessionId?: number;
  }): Promise<number> {
    return this.createSession({
      userId: params.userId,
      jti: params.newJti,
      installationId: params.installationId,
      deviceName: params.deviceName,
      platform: params.platform,
      replaceSessionId: params.replaceSessionId,
    });
  }

  async revokeSessionForUser(userId: string, jti: string): Promise<void> {
    const sessionId = await this.devicesRepo.findSessionIdByJti(userId, jti);
    await this.devicesRepo.revokeMatchingSessions(
      userId,
      { jti },
      this.clock.nowSeconds(),
    );
    if (sessionId != null) await this.disconnectSessions(userId, [sessionId]);
  }

  private sessionLimitError(sessions: DeviceRecord[]): AppError {
    const message = `An account may have at most ${MAX_ACTIVE_SESSIONS} active sessions`;
    return new AppError(
      'SESSION_LIMIT_REACHED',
      message,
      409,
      {
        legacyBody: {
          error: 'SESSION_LIMIT_REACHED',
          code: 'SESSION_LIMIT_REACHED',
          message,
          sessions: sessions.map(toDeviceDto),
        },
      },
    );
  }
}
