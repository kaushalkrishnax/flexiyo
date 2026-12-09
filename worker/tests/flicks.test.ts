import { SELF } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import { db, resetDatabase, seedUser, tokenFor } from './support.js';

const ALICE = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const BOB = 'bbbbbbbb-bbbb-4bbb-9bbb-bbbbbbbbbbbb';
const CAROL = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';

beforeEach(async () => {
  await resetDatabase();
  await seedUser(ALICE);
  await seedUser(BOB);
  await seedUser(CAROL);
});

describe('flicks API', () => {
  it('enforces mutual follow visibility and view policy limits', async () => {
    const aliceToken = await tokenFor(ALICE);
    const bobToken = await tokenFor(BOB);
    const carolToken = await tokenFor(CAROL);

    await db
      .prepare('INSERT INTO followers (follower_profile_id, following_profile_id) VALUES (?, ?)')
      .bind(`profile-${ALICE}`, `profile-${BOB}`)
      .run();
    await db
      .prepare('INSERT INTO followers (follower_profile_id, following_profile_id) VALUES (?, ?)')
      .bind(`profile-${BOB}`, `profile-${ALICE}`)
      .run();
    await db
      .prepare('INSERT INTO followers (follower_profile_id, following_profile_id) VALUES (?, ?)')
      .bind(`profile-${CAROL}`, `profile-${BOB}`)
      .run();

    const uploadOnce = await SELF.fetch(
      new Request('https://example.com/api/flicks?cameraView=front&viewPolicy=once', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${bobToken}`,
          'Content-Type': 'image/jpeg',
        },
        body: new Uint8Array([1, 2, 3, 4]),
      }),
    );
    expect(uploadOnce.status).toBe(201);
    const flickOnce = (await uploadOnce.json()) as { id: string; flickUrl: string };
    expect(flickOnce.flickUrl).toBe(`/api/flicks/${flickOnce.id}/media`);

    const uploadTwice = await SELF.fetch(
      new Request('https://example.com/api/flicks?cameraView=rear&viewPolicy=twice', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${bobToken}`,
          'Content-Type': 'image/jpeg',
        },
        body: new Uint8Array([5, 6, 7, 8]),
      }),
    );
    expect(uploadTwice.status).toBe(201);
    const flickTwice = (await uploadTwice.json()) as { id: string };

    const carolList = await SELF.fetch(
      new Request('https://example.com/api/flicks', {
        headers: { Authorization: `Bearer ${carolToken}` },
      }),
    );
    expect(carolList.status).toBe(200);
    const carolBody = (await carolList.json()) as { flicks: unknown[] };
    expect(carolBody.flicks).toHaveLength(0);

    const carolView = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickOnce.id}/view`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${carolToken}` },
      }),
    );
    expect(carolView.status).toBe(403);

    const aliceList1 = await SELF.fetch(
      new Request('https://example.com/api/flicks', {
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(aliceList1.status).toBe(200);
    const aliceBody1 = (await aliceList1.json()) as { flicks: Array<{ id: string }> };
    expect(aliceBody1.flicks.map((f) => f.id)).toEqual([flickOnce.id, flickTwice.id]);

    const mediaRes = await SELF.fetch(
      new Request(`https://example.com${flickOnce.flickUrl}`, {
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(mediaRes.status).toBe(200);
    expect(new Uint8Array(await mediaRes.arrayBuffer())).toEqual(new Uint8Array([1, 2, 3, 4]));

    const viewOnce1 = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickOnce.id}/view`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(viewOnce1.status).toBe(200);
    expect(await viewOnce1.json()).toEqual({ ok: true, viewTimes: 'once', exhausted: true });

    const viewOnce2 = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickOnce.id}/view`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(viewOnce2.status).toBe(410);

    const viewTwice1 = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickTwice.id}/view`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(viewTwice1.status).toBe(200);
    expect(await viewTwice1.json()).toEqual({ ok: true, viewTimes: 'once', exhausted: false });

    const aliceList2 = await SELF.fetch(
      new Request('https://example.com/api/flicks', {
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    const aliceBody2 = (await aliceList2.json()) as { flicks: Array<{ id: string }> };
    expect(aliceBody2.flicks.map((f) => f.id)).toEqual([flickTwice.id]);

    const viewTwice2 = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickTwice.id}/view`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(viewTwice2.status).toBe(200);
    expect(await viewTwice2.json()).toEqual({ ok: true, viewTimes: 'twice', exhausted: true });

    const aliceList3 = await SELF.fetch(
      new Request('https://example.com/api/flicks', {
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    const aliceBody3 = (await aliceList3.json()) as { flicks: Array<{ id: string }> };
    expect(aliceBody3.flicks).toHaveLength(0);
  });
});
