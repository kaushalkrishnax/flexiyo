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
  it('enforces mutual follow visibility, captions, single-view, reactions, and delete', async () => {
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

    const uploadWithCaption = await SELF.fetch(
      new Request('https://example.com/api/flicks?cameraView=front&caption=GOLDEN+HOUR', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${bobToken}`,
          'Content-Type': 'image/jpeg',
        },
        body: new Uint8Array([1, 2, 3, 4]),
      }),
    );
    expect(uploadWithCaption.status).toBe(201);
    const flickOne = (await uploadWithCaption.json()) as {
      id: string;
      flickUrl: string;
      caption: string | null;
    };
    expect(flickOne.flickUrl).toBe(`/api/flicks/${flickOne.id}/media`);
    expect(flickOne.caption).toBe('GOLDEN HOUR');

    const uploadPlain = await SELF.fetch(
      new Request('https://example.com/api/flicks?cameraView=rear', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${bobToken}`,
          'Content-Type': 'image/jpeg',
        },
        body: new Uint8Array([5, 6, 7, 8]),
      }),
    );
    expect(uploadPlain.status).toBe(201);
    const flickTwo = (await uploadPlain.json()) as {
      id: string;
      caption: string | null;
    };
    expect(flickTwo.caption).toBeNull();

    // Non-mutual follower Carol cannot list or view Bob's flicks.
    const carolList = await SELF.fetch(
      new Request('https://example.com/api/flicks', {
        headers: { Authorization: `Bearer ${carolToken}` },
      }),
    );
    expect(carolList.status).toBe(200);
    const carolBody = (await carolList.json()) as { flicks: unknown[] };
    expect(carolBody.flicks).toHaveLength(0);

    const carolView = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickOne.id}/view`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${carolToken}` },
      }),
    );
    expect(carolView.status).toBe(403);

    // Mutual follower Alice sees both unseen flicks.
    const aliceList1 = await SELF.fetch(
      new Request('https://example.com/api/flicks', {
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(aliceList1.status).toBe(200);
    const aliceBody1 = (await aliceList1.json()) as {
      flicks: Array<{ id: string; caption: string | null }>;
    };
    expect(aliceBody1.flicks.map((f) => ({ id: f.id, caption: f.caption }))).toEqual([
      { id: flickOne.id, caption: 'GOLDEN HOUR' },
      { id: flickTwo.id, caption: null },
    ]);

    const mediaRes = await SELF.fetch(
      new Request(`https://example.com${flickOne.flickUrl}`, {
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(mediaRes.status).toBe(200);
    expect(new Uint8Array(await mediaRes.arrayBuffer())).toEqual(new Uint8Array([1, 2, 3, 4]));

    const viewOne1 = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickOne.id}/view`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(viewOne1.status).toBe(200);
    expect(await viewOne1.json()).toEqual({ ok: true, reaction: null, exhausted: true });

    // Alice cannot view flickOne again.
    const viewOne2 = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickOne.id}/view`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(viewOne2.status).toBe(410);

    // Alice reacts with an emoji on flickOne.
    const reactRes = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickOne.id}/react`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${aliceToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ reaction: '❤️' }),
      }),
    );
    expect(reactRes.status).toBe(200);
    expect(await reactRes.json()).toEqual({ ok: true, reaction: '❤️' });

    // Bob's /api/flicks/mine shows topReaction ❤️ count 1 and Alice's reaction row.
    const bobMine = await SELF.fetch(
      new Request('https://example.com/api/flicks/mine', {
        headers: { Authorization: `Bearer ${bobToken}` },
      }),
    );
    expect(bobMine.status).toBe(200);
    const bobMineBody = (await bobMine.json()) as {
      flicks: Array<{
        id: string;
        topReaction: { emoji: string; count: number } | null;
        reactions: Array<{ profileId: string; emoji: string }>;
      }>;
    };
    const mineOne = bobMineBody.flicks.find((f) => f.id === flickOne.id)!;
    expect(mineOne.topReaction).toEqual({ emoji: '❤️', count: 1 });
    expect(mineOne.reactions).toHaveLength(1);
    expect(mineOne.reactions[0].profileId).toBe(`profile-${ALICE}`);
    expect(mineOne.reactions[0].emoji).toBe('❤️');

    // Alice can no longer delete Bob's flick; Bob can delete it.
    const aliceDelete = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickTwo.id}`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(aliceDelete.status).toBe(403);

    const bobDelete = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${flickTwo.id}`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${bobToken}` },
      }),
    );
    expect(bobDelete.status).toBe(200);
  });

  it('hides flicks older than 24 hours from viewers while keeping them in author archive', async () => {
    const aliceToken = await tokenFor(ALICE);
    const bobToken = await tokenFor(BOB);

    const upload = await SELF.fetch(
      new Request('https://example.com/api/flicks?cameraView=rear', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${bobToken}`,
          'Content-Type': 'image/jpeg',
        },
        body: new Uint8Array([9, 8, 7, 6]),
      }),
    );
    expect(upload.status).toBe(201);
    const { id: oldFlickId, flickUrl } = (await upload.json()) as {
      id: string;
      flickUrl: string;
    };

    const expiredAt = Math.floor(Date.now() / 1000) - 24 * 60 * 60 - 60;
    await db
      .prepare('UPDATE flicks SET created_at = ? WHERE id = ?')
      .bind(expiredAt, oldFlickId)
      .run();

    // Establish mutual follow after the flick already expired.
    await db
      .prepare('INSERT INTO followers (follower_profile_id, following_profile_id) VALUES (?, ?)')
      .bind(`profile-${ALICE}`, `profile-${BOB}`)
      .run();
    await db
      .prepare('INSERT INTO followers (follower_profile_id, following_profile_id) VALUES (?, ?)')
      .bind(`profile-${BOB}`, `profile-${ALICE}`)
      .run();

    const aliceList = await SELF.fetch(
      new Request('https://example.com/api/flicks', {
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(aliceList.status).toBe(200);
    const aliceBody = (await aliceList.json()) as { flicks: unknown[] };
    expect(aliceBody.flicks).toHaveLength(0);

    const mediaRes = await SELF.fetch(
      new Request(`https://example.com${flickUrl}`, {
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(mediaRes.status).toBe(410);

    const viewRes = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${oldFlickId}/view`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(viewRes.status).toBe(410);

    const reactRes = await SELF.fetch(
      new Request(`https://example.com/api/flicks/${oldFlickId}/react`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${aliceToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ reaction: '🔥' }),
      }),
    );
    expect(reactRes.status).toBe(410);

    // Author still keeps the expired flick in /api/flicks/mine.
    const bobMine = await SELF.fetch(
      new Request('https://example.com/api/flicks/mine', {
        headers: { Authorization: `Bearer ${bobToken}` },
      }),
    );
    expect(bobMine.status).toBe(200);
    const bobMineBody = (await bobMine.json()) as { flicks: Array<{ id: string }> };
    expect(bobMineBody.flicks.some((f) => f.id === oldFlickId)).toBe(true);
  });
});
