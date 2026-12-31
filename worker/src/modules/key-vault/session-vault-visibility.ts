import type { SqlDatabase } from '../../core/db.js';

export type HiddenReason = 'locked_key_vault' | null;

export interface SessionVaultVisibility {
  /** Oldest created_at (Unix seconds) visible in this session, or null when no vault exists or all are unlocked. */
  visibleSinceAt: number | null;
  /** Whether the user has at least one locked older vault that is not unlocked in this session. */
  hasLockedOlderVault: boolean;
  /** Vault IDs unlocked in this session. */
  unlockedVaultIds: string[];
}

export function parseUnlockedVaultIds(raw: string | null | undefined): string[] {
  if (!raw) return [];
  try {
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed.filter((v): v is string => typeof v === 'string' && v.length > 0);
  } catch {
    return [];
  }
}

export function toUnixSeconds(value: unknown): number | null {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return value > 1e12 ? Math.floor(value / 1000) : Math.floor(value);
  }
  if (typeof value === 'string' && value.length > 0) {
    const parsed = Date.parse(value);
    if (Number.isFinite(parsed)) return Math.floor(parsed / 1000);
  }
  return null;
}

export function filterByVaultVisibility<T extends Record<string, unknown>>(
  items: T[],
  visibleSinceAt: number | null,
): { items: T[]; hiddenReason: HiddenReason } {
  if (visibleSinceAt === null) {
    return { items, hiddenReason: null };
  }
  const filtered: T[] = [];
  let hidden = false;
  for (const item of items) {
    const ts = toUnixSeconds(item['createdAt'] ?? item['created_at']);
    if (ts !== null && ts < visibleSinceAt) {
      hidden = true;
      continue;
    }
    filtered.push(item);
  }
  return { items: filtered, hiddenReason: hidden ? 'locked_key_vault' : null };
}

export async function getSessionVaultVisibility(
  db: SqlDatabase,
  userId: string,
  jti: string | null | undefined,
): Promise<SessionVaultVisibility> {
  const vaultRs = await db
    .prepare(
      `SELECT vault_id, created_at
       FROM user_key_vault
       WHERE user_id = ?
       ORDER BY created_at DESC, vault_id DESC`,
    )
    .bind(userId)
    .all<{ vault_id: string; created_at: number }>();
  const vaults = vaultRs.results ?? [];
  if (vaults.length <= 1) {
    return {
      visibleSinceAt: null,
      hasLockedOlderVault: false,
      unlockedVaultIds: [],
    };
  }

  let unlockedIds: string[] = [];
  if (jti) {
    const sessionRow = await db
      .prepare(
        `SELECT unlocked_vault_ids
         FROM user_sessions
         WHERE user_id = ? AND jti = ?
         LIMIT 1`,
      )
      .bind(userId, jti)
      .first<{ unlocked_vault_ids: string | null }>();
    unlockedIds = parseUnlockedVaultIds(sessionRow?.unlocked_vault_ids);
  }

  const unlockedSet = new Set(unlockedIds);
  // Newest vault is primary and always visible.
  let visibleSinceAt = vaults[0].created_at;
  let hasLockedOlderVault = false;

  for (let i = 1; i < vaults.length; i += 1) {
    const v = vaults[i];
    if (unlockedSet.has(v.vault_id)) {
      if (v.created_at < visibleSinceAt) {
        visibleSinceAt = v.created_at;
      }
    } else {
      hasLockedOlderVault = true;
    }
  }

  return {
    visibleSinceAt: hasLockedOlderVault ? visibleSinceAt : null,
    hasLockedOlderVault,
    unlockedVaultIds: unlockedIds,
  };
}
