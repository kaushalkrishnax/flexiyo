import { beforeEach, describe, expect, it } from 'vitest';
import worker from '../src/index.js';
import { verifyJWT } from '../src/ports/crypto.port.js';
import { resetDatabase, seedUser, testEnv, tokenFor } from './support.js';

const mockCtx = {
  waitUntil: () => {},
  passThroughOnException: () => {},
} as unknown as ExecutionContext;

describe('WebSocket ticket authentication', () => {
  beforeEach(async () => {
    await resetDatabase();
    await seedUser('ws-user');
  });

  it('POST /api/auth/ws-ticket returns a 30s ws_ticket', async () => {
    const token = await tokenFor('ws-user');
    const res = await worker.fetch(
      new Request('http://localhost/api/auth/ws-ticket', {
        method: 'POST',
        headers: { Authorization: `Bearer ${token}` },
      }),
      testEnv,
      mockCtx,
    );

    expect(res.status).toBe(200);
    const body = (await res.json()) as { ticket: string; expiresIn: number };
    expect(body.expiresIn).toBe(30);
    expect(typeof body.ticket).toBe('string');

    const claims = await verifyJWT(body.ticket, testEnv.JWT_SECRET);
    const sessionClaims = await verifyJWT(token, testEnv.JWT_SECRET);
    expect(claims).not.toBeNull();
    expect(claims?.sub).toBe('ws-user');
    expect(claims?.typ).toBe('ws_ticket');
    expect(claims?.jti).toBe(sessionClaims?.jti);
    expect((claims!.exp as number) - (claims!.iat as number)).toBe(30);
  });

  it('rejects raw access JWT passed in ?token= on WebSocket upgrade', async () => {
    const token = await tokenFor('ws-user');
    const res = await worker.fetch(
      new Request(`http://localhost/api/ws/inbox?token=${encodeURIComponent(token)}`, {
        headers: { Upgrade: 'websocket' },
      }),
      testEnv,
      mockCtx,
    );
    expect(res.status).toBe(401);
  });
});
