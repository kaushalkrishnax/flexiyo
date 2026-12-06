import type { SqlDatabase } from '../database/turso.js';

/** Maps profile ids to the account that owns them. Missing ids are omitted. */
export async function profileUserMap(
  db: SqlDatabase,
  profileIds: string[],
): Promise<Map<string, string>> {
  const unique = [...new Set(profileIds.filter((id) => id.length > 0))];
  if (unique.length === 0) return new Map();
  const placeholders = unique.map(() => '?').join(', ');
  const rows = await db
    .prepare(
      `SELECT id, user_id FROM user_profiles WHERE id IN (${placeholders})`,
    )
    .bind(...unique)
    .all<{ id: string; user_id: string }>();
  return new Map((rows.results ?? []).map((row) => [row.id, row.user_id]));
}

export async function profileUserId(
  db: SqlDatabase,
  profileId: string,
): Promise<string | null> {
  const row = await db
    .prepare('SELECT user_id FROM user_profiles WHERE id = ? LIMIT 1')
    .bind(profileId)
    .first<{ user_id: string }>();
  return row?.user_id ?? null;
}

export async function primaryProfileId(
  db: SqlDatabase,
  userId: string,
): Promise<string | null> {
  const row = await db
    .prepare(
      'SELECT id FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1',
    )
    .bind(userId)
    .first<{ id: string }>();
  return row?.id ?? null;
}

export async function profileIdsForUser(
  db: SqlDatabase,
  userId: string,
): Promise<string[]> {
  const rows = await db
    .prepare('SELECT id FROM user_profiles WHERE user_id = ?')
    .bind(userId)
    .all<{ id: string }>();
  return (rows.results ?? []).map((row) => row.id);
}
