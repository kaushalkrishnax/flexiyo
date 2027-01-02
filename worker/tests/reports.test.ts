import { generateKeyPairSync } from 'node:crypto';
import { beforeEach, describe, expect, it } from 'vitest';
import worker from '../src/index.js';
import type { Env } from '../src/types.js';
import { db, resetDatabase, seedUser, testEnv, tokenFor } from './support.js';

const REPORT_REASONS = [
  'csae_csam',
  'harassment',
  'hate_speech',
  'nudity',
  'spam',
  'impersonation',
  'other',
] as const;

const { publicKey: testAdminPublicKey } = generateKeyPairSync('rsa', {
  modulusLength: 2048,
});
const TEST_ADMIN_PUBLIC_KEY_PEM = testAdminPublicKey
  .export({ type: 'spki', format: 'pem' })
  .toString();

const reportsEnv: Env = {
  ...testEnv,
  ADMIN_REPORT_PUBLIC_KEY: TEST_ADMIN_PUBLIC_KEY_PEM,
};

async function clearReportsTables(): Promise<void> {
  const tables = ['ugc_reports', 'messages', 'chats', 'flicks'];
  const existingRows = await db
    .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
    .all<{ name: string }>();
  const existing = new Set(existingRows.results.map((r) => r.name));
  const toClear = tables.filter((t) => existing.has(t));
  if (toClear.length > 0) {
    await db.batch(toClear.map((t) => db.prepare(`DELETE FROM ${t}`)));
  }
}

async function seedChatAndMessage(params: {
  chatId: string;
  messageId: string;
  senderProfileId: string;
  recipientProfileId: string;
}): Promise<void> {
  const now = Math.floor(Date.now() / 1000);
  await db.batch([
    db
      .prepare(
        `INSERT INTO chats (id, profile_a_id, profile_b_id, created_at)
         VALUES (?, ?, ?, ?)`,
      )
      .bind(params.chatId, params.senderProfileId, params.recipientProfileId, now),
    db
      .prepare(
        `INSERT INTO messages (
           id, chat_id, sender_profile_id, type, v0_content, key_epoch, created_at
         ) VALUES (?, ?, ?, 'signal', ?, 1, ?)`,
      )
      .bind(
        params.messageId,
        params.chatId,
        params.senderProfileId,
        JSON.stringify({ c: 'cipher', n: 'nonce', t: 'tag', k: 1 }),
        now,
      ),
  ]);
}

const mockCtx = {
  waitUntil: () => {},
  passThroughOnException: () => {},
} as unknown as ExecutionContext;

async function postReport(token: string, body: Record<string, unknown>): Promise<Response> {
  return worker.fetch(
    new Request('http://localhost/api/v1/reports', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(body),
    }),
    reportsEnv,
    mockCtx,
  );
}

async function getMyReports(token: string): Promise<Response> {
  return worker.fetch(
    new Request('http://localhost/api/v1/reports', {
      method: 'GET',
      headers: {
        Authorization: `Bearer ${token}`,
      },
    }),
    reportsEnv,
    mockCtx,
  );
}

describe('reports API contract', () => {
  beforeEach(async () => {
    await clearReportsTables();
    await resetDatabase();
    await seedUser('reporter');
    await seedUser('target');
    await seedUser('other');
  });

  it('POST /api/v1/reports accepts reason and optional details and returns only { reportId, status }', async () => {
    const token = await tokenFor('reporter');
    const res = await postReport(token, {
      type: 'profile',
      contentId: 'profile-target',
      reason: 'harassment',
      details: 'Repeated unwanted messages after blocking attempts.',
    });

    expect(res.status).toBe(201);
    const body = (await res.json()) as Record<string, unknown>;
    expect(Object.keys(body).sort()).toEqual(['reportId', 'status']);
    expect(typeof body.reportId).toBe('string');
    expect((body.reportId as string).length).toBeGreaterThan(0);
    expect(body.status).toBe('pending');
  });

  it('rejects argon2idHash via strict request schema', async () => {
    const token = await tokenFor('reporter');
    const res = await postReport(token, {
      type: 'profile',
      contentId: 'profile-target',
      reason: 'spam',
      argon2idHash: 'deadbeef'.repeat(8),
    });

    expect(res.status).toBe(400);
  });

  it('accepts all ReportReasonOption enum values and rejects unknown reasons', async () => {
    const token = await tokenFor('reporter');
    for (const reason of REPORT_REASONS) {
      const res = await postReport(token, {
        type: 'profile',
        contentId: 'profile-target',
        reason,
      });
      expect(res.status, `reason=${reason}`).toBe(201);
    }

    const bad = await postReport(token, {
      type: 'profile',
      contentId: 'profile-target',
      reason: 'not_a_real_reason',
    });
    expect(bad.status).toBe(400);
  });

  it('enforces details optional with max 1000 characters', async () => {
    const token = await tokenFor('reporter');

    const omitted = await postReport(token, {
      type: 'profile',
      contentId: 'profile-target',
      reason: 'other',
    });
    expect(omitted.status).toBe(201);

    const exact = await postReport(token, {
      type: 'profile',
      contentId: 'profile-target',
      reason: 'other',
      details: 'a'.repeat(1000),
    });
    expect(exact.status).toBe(201);

    const tooLong = await postReport(token, {
      type: 'profile',
      contentId: 'profile-target',
      reason: 'other',
      details: 'a'.repeat(1001),
    });
    expect(tooLong.status).toBe(400);
  });

  it('prevents reporting own content', async () => {
    const token = await tokenFor('reporter');

    const selfProfile = await postReport(token, {
      type: 'profile',
      contentId: 'profile-reporter',
      reason: 'impersonation',
    });
    expect(selfProfile.status).toBe(400);

    await seedChatAndMessage({
      chatId: 'chat-self-msg',
      messageId: 'msg-self',
      senderProfileId: 'profile-reporter',
      recipientProfileId: 'profile-target',
    });
    const selfMessage = await postReport(token, {
      type: 'message',
      contentId: 'msg-self',
      reason: 'harassment',
    });
    expect(selfMessage.status).toBe(400);
  });

  it('enforces 15 reports per hour rate limit per reporter profile', async () => {
    const token = await tokenFor('reporter');
    for (let i = 0; i < 15; i += 1) {
      const res = await postReport(token, {
        type: 'profile',
        contentId: 'profile-target',
        reason: 'spam',
      });
      expect(res.status, `attempt=${i + 1}`).toBe(201);
    }

    const limited = await postReport(token, {
      type: 'profile',
      contentId: 'profile-target',
      reason: 'spam',
    });
    expect(limited.status).toBe(429);
  });

  it('GET /api/v1/reports returns only caller reports with safe projection', async () => {
    const reporterToken = await tokenFor('reporter');
    const otherToken = await tokenFor('other');

    const createRes = await postReport(reporterToken, {
      type: 'profile',
      contentId: 'profile-target',
      reason: 'hate_speech',
      details: 'Offensive bio content',
    });
    expect(createRes.status).toBe(201);
    const { reportId } = (await createRes.json()) as { reportId: string };

    const otherCreate = await postReport(otherToken, {
      type: 'profile',
      contentId: 'profile-target',
      reason: 'spam',
    });
    expect(otherCreate.status).toBe(201);
    const { reportId: otherReportId } = (await otherCreate.json()) as { reportId: string };

    const listRes = await getMyReports(reporterToken);
    expect(listRes.status).toBe(200);
    const body = (await listRes.json()) as { reports: Array<Record<string, unknown>> };
    expect(Array.isArray(body.reports)).toBe(true);
    expect(body.reports).toHaveLength(1);

    const item = body.reports[0];
    expect(item.id).toBe(reportId);
    expect(item.id).not.toBe(otherReportId);
    expect(item.type).toBe('profile');
    expect(item.reason).toBe('hate_speech');
    expect(item.status).toBe('pending');
    expect(typeof item.createdAt).toBe('number');
    expect(typeof item.updatedAt).toBe('number');
    expect(typeof item.targetLabel).toBe('string');
    expect(Array.isArray(item.timeline)).toBe(true);

    const allowedKeys = new Set([
      'id',
      'type',
      'reason',
      'status',
      'createdAt',
      'updatedAt',
      'targetLabel',
      'timeline',
      'resolvedNote',
    ]);
    for (const key of Object.keys(item)) {
      expect(allowedKeys.has(key), `unexpected field leaked: ${key}`).toBe(true);
    }

    expect(item).not.toHaveProperty('content');
    expect(item).not.toHaveProperty('reporter_session_id');
    expect(item).not.toHaveProperty('reporterSessionId');
    expect(item).not.toHaveProperty('reported_profile_id');
    expect(item).not.toHaveProperty('reportedProfileId');
    expect(item).not.toHaveProperty('argon2idHash');
    expect(item).not.toHaveProperty('passphrase');
  });
});
