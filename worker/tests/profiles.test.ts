import { SELF } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import { db, resetDatabase, seedUser, tokenFor } from './support.js';

const ALICE = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const BOB = 'bbbbbbbb-bbbb-4bbb-9bbb-bbbbbbbbbbbb';

beforeEach(async () => {
  await resetDatabase();
  await seedUser(ALICE, 'alice@example.com');
  await seedUser(BOB, 'bob@example.com');
});

describe('profiles and followers API', () => {
  it('removes profile images only for the owning user', async () => {
    const aliceToken = await tokenFor(ALICE);
    const bobToken = await tokenFor(BOB);
    const profileId = `profile-${ALICE}`;
    await db
      .prepare('UPDATE user_profiles SET avatar_url = ?, banner_url = ? WHERE id = ?')
      .bind(
        'https://cdn.example.com/avatars/alice.webp',
        'https://cdn.example.com/banners/alice.webp',
        profileId,
      )
      .run();

    const forbiddenRes = await SELF.fetch(
      new Request(`https://example.com/api/profiles/${profileId}/avatar`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${bobToken}` },
      }),
    );
    expect(forbiddenRes.status).toBe(403);

    const deleteRes = await SELF.fetch(
      new Request(`https://example.com/api/profiles/${profileId}/avatar`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(deleteRes.status).toBe(200);
    const body = (await deleteRes.json()) as {
      profile: { avatar_url: string | null; banner_url: string | null };
    };
    expect(body.profile.avatar_url).toBeNull();
    expect(body.profile.banner_url).toBe('https://cdn.example.com/banners/alice.webp');
  });

  it('validates username availability with strict handle regex', async () => {
    const bad = await SELF.fetch(
      new Request('https://example.com/api/profiles/username-available?username=BadUser!'),
    );
    expect(bad.status).toBe(200);
    expect(((await bad.json()) as { available: boolean }).available).toBe(false);

    const ok = await SELF.fetch(
      new Request('https://example.com/api/profiles/username-available?username=demo_.person'),
    );
    expect(ok.status).toBe(200);
    expect(((await ok.json()) as { available: boolean }).available).toBe(true);
  });

  it('creates sequential profiles and enforces privacy boundary on public fetch', async () => {
    const aliceToken = await tokenFor(ALICE);

    const createRes = await SELF.fetch(
      new Request('https://example.com/api/users/me/profiles', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${aliceToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          username: 'alice.second',
          name: 'Alice Second',
          pronouns: ['she', 'her'],
          bio_work: 'Designer',
          bio_text: 'Design & code',
          bio_links: [{ label: 'Site', url: 'https://example.com' }],
          based_in: 'India',
        }),
      }),
    );
    expect(createRes.status).toBe(201);
    const created = (await createRes.json()) as Record<string, unknown>;
    expect(created.profile_number).toBe(2);
    expect(created.user_id).toBe(ALICE);

    const listRes = await SELF.fetch(
      new Request('https://example.com/api/users/me/profiles', {
        headers: { Authorization: `Bearer ${aliceToken}` },
      }),
    );
    expect(listRes.status).toBe(200);
    const listBody = (await listRes.json()) as { profiles: Array<Record<string, unknown>> };
    expect(listBody.profiles.map((p) => p.profile_number)).toEqual([1, 2]);

    const pubRes = await SELF.fetch(
      new Request(`https://example.com/api/profiles/${created.id}`),
    );
    expect(pubRes.status).toBe(200);
    const pubBody = (await pubRes.json()) as Record<string, unknown>;
    expect(pubBody.user_id).toBeUndefined();
    expect(pubBody.email).toBeUndefined();
    expect(pubBody.password_hash).toBeUndefined();
    expect(pubBody.username).toBe('alice.second');
  });

  it('updates atomic follow/following/mates counts and blocks self-follow', async () => {
    const aliceToken = await tokenFor(ALICE);
    const bobToken = await tokenFor(BOB);
    const aliceProfile = `profile-${ALICE}`;
    const bobProfile = `profile-${BOB}`;

    const selfFollow = await SELF.fetch(
      new Request(`https://example.com/api/profiles/${aliceProfile}/follow`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${aliceToken}`,
          'X-Profile-Id': aliceProfile,
        },
      }),
    );
    expect(selfFollow.status).toBe(400);

    const followRes = await SELF.fetch(
      new Request(`https://example.com/api/profiles/${bobProfile}/follow`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${aliceToken}`,
          'X-Profile-Id': aliceProfile,
        },
      }),
    );
    expect(followRes.status).toBe(200);
    const followData = (await followRes.json()) as {
      is_following: boolean;
      followers_count: number;
      mates_count: number;
    };
    expect(followData.is_following).toBe(true);
    expect(followData.followers_count).toBe(1);
    expect(followData.mates_count).toBe(0);

    const followBackRes = await SELF.fetch(
      new Request(`https://example.com/api/profiles/${aliceProfile}/follow`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${bobToken}`,
          'X-Profile-Id': bobProfile,
        },
      }),
    );
    expect(followBackRes.status).toBe(200);
    const followBackData = (await followBackRes.json()) as { mates_count: number };
    expect(followBackData.mates_count).toBe(1);

    const matesRes = await SELF.fetch(
      new Request(`https://example.com/api/profiles/${aliceProfile}/mates`, {
        headers: {
          Authorization: `Bearer ${aliceToken}`,
          'X-Profile-Id': aliceProfile,
        },
      }),
    );
    expect(matesRes.status).toBe(200);
    const matesBody = (await matesRes.json()) as {
      profiles: Array<Record<string, unknown>>;
    };
    expect(matesBody.profiles).toHaveLength(1);
    expect(matesBody.profiles[0].id).toBe(bobProfile);
    expect(matesBody.profiles[0].user_id).toBeUndefined();

    const unfollowRes = await SELF.fetch(
      new Request(`https://example.com/api/profiles/${bobProfile}/follow`, {
        method: 'DELETE',
        headers: {
          Authorization: `Bearer ${aliceToken}`,
          'X-Profile-Id': aliceProfile,
        },
      }),
    );
    expect(unfollowRes.status).toBe(200);
    const unfollowData = (await unfollowRes.json()) as {
      is_following: boolean;
      followers_count: number;
      mates_count: number;
    };
    expect(unfollowData.is_following).toBe(false);
    expect(unfollowData.followers_count).toBe(0);
    expect(unfollowData.mates_count).toBe(0);
  });
});
