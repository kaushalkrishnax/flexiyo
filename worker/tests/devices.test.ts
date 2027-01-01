import { beforeEach, describe, expect, it } from 'vitest';
import type { Clock } from '../src/core/clock.js';
import { DevicesService } from '../src/modules/devices/devices.service.js';
import { DevicesTursoRepository } from '../src/modules/devices/devices.turso.repository.js';
import type { RealtimePort } from '../src/ports/realtime.port.js';
import { countRows, db, resetDatabase, seedUser } from './support.js';

const testUserId = 'multi-device-user';

const clock: Clock = {
  now: () => new Date(1_700_000_000_000),
  nowMs: () => 1_700_000_000_000,
  nowSeconds: () => 1_700_000_000,
};

const realtime: RealtimePort = {
  broadcastToRoom: async () => ({ ok: true, delivered: 0 }),
  disconnectDevice: async () => {},
  notifyInboxes: async () => new Set<string>(),
};

describe('login sessions', () => {
  beforeEach(async () => {
    await resetDatabase();
    await seedUser(testUserId);
  });

  it('keeps other sessions active and replaces a relogged installation', async () => {
    const devices = new DevicesService(new DevicesTursoRepository(db), realtime, clock);

    await devices.createSession({
      userId: testUserId,
      jti: 'first-jti',
      installationId: 'first-installation',
    });
    await devices.createSession({
      userId: testUserId,
      jti: 'second-jti',
      installationId: 'second-installation',
    });
    await devices.createSession({
      userId: testUserId,
      jti: 'second-relogin-jti',
      installationId: 'second-installation',
    });

    const result = await devices.listDevices(testUserId);
    expect(result.devices).toHaveLength(2);
    expect(result.devices.map((device) => device.installationId)).toEqual([
      'first-installation',
      'second-installation',
    ]);
    expect(
      await countRows(
        'SELECT COUNT(*) AS n FROM token_revocations WHERE user_id = ?',
        testUserId,
      ),
    ).toBe(1);
  });

  it('limits an account to five active sessions', async () => {
    const devices = new DevicesService(new DevicesTursoRepository(db), realtime, clock);

    for (let index = 0; index < 5; index += 1) {
      await devices.createSession({
        userId: testUserId,
        jti: `session-${index}`,
        installationId: `installation-${index}`,
      });
    }

    await expect(
      devices.createSession({
        userId: testUserId,
        jti: 'sixth-session',
        installationId: 'installation-5',
      }),
    ).rejects.toMatchObject({
      code: 'SESSION_LIMIT_REACHED',
      details: {
        legacyBody: {
          sessions: expect.arrayContaining([
            expect.objectContaining({ installationId: 'installation-0' }),
          ]),
        },
      },
    });
    expect((await devices.listDevices(testUserId)).devices).toHaveLength(5);
  });

  it('replaces the selected active session when a sixth installation logs in', async () => {
    const devices = new DevicesService(new DevicesTursoRepository(db), realtime, clock);
    const sessionIds: number[] = [];
    for (let index = 0; index < 5; index += 1) {
      sessionIds.push(
        await devices.createSession({
          userId: testUserId,
          jti: `session-${index}`,
          installationId: `installation-${index}`,
          deviceName: `Device ${index}`,
          platform: 'android',
        }),
      );
    }

    const newSessionId = await devices.createSession({
      userId: testUserId,
      jti: 'sixth-session',
      installationId: 'installation-5',
      deviceName: 'New device',
      platform: 'ios',
      replaceSessionId: sessionIds[0],
    });

    const sessions = (await devices.listDevices(testUserId)).devices;
    expect(sessions).toHaveLength(5);
    expect(sessions.map((session) => session.sessionId)).not.toContain(sessionIds[0]);
    expect(sessions.map((session) => session.sessionId)).toContain(newSessionId);
    expect(sessions.find((session) => session.sessionId === newSessionId)).toMatchObject({
      deviceName: 'New device',
      platform: 'ios',
    });
    expect(
      await countRows(
        'SELECT COUNT(*) AS n FROM token_revocations WHERE user_id = ?',
        testUserId,
      ),
    ).toBe(1);
  });

  it('revokes only the selected session', async () => {
    const devices = new DevicesService(new DevicesTursoRepository(db), realtime, clock);
    const sessionId = await devices.createSession({
      userId: testUserId,
      jti: 'session-to-revoke',
      installationId: 'installation-to-revoke',
    });
    await devices.createSession({
      userId: testUserId,
      jti: 'session-to-keep',
      installationId: 'installation-to-keep',
    });

    await devices.revokeSession(testUserId, String(sessionId));

    const result = await devices.listDevices(testUserId);
    expect(result.devices.map((device) => device.installationId)).toEqual([
      'installation-to-keep',
    ]);
    expect(
      await countRows(
        'SELECT COUNT(*) AS n FROM token_revocations WHERE user_id = ?',
        testUserId,
      ),
    ).toBe(1);
  });
});
