import type { SqlDatabase } from '../../core/db.js';

export type HiddenReason = 'locked_key_vault' | null;

export interface SessionVaultVisibility {
  activeVaultId: string | null;
  lockedVaultIds: string[];
  unlockedVaultIds: string[];
}

export function parseUnlockedVaultIds(raw: string | null | undefined): string[] {
  if (!raw) return [];
  try {
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed.filter((value): value is string => typeof value === 'string' && value.length > 0);
  } catch {
    return [];
  }
}

export function filterByVaultVisibility<T extends Record<string, unknown>>(
  items: T[],
  lockedVaultIds: string[],
): { items: T[]; hiddenReason: HiddenReason } {
  const locked = new Set(lockedVaultIds);
  const visible: T[] = [];
  let hidden = false;
  for (const item of items) {
    const vaultId = item['vaultId'] ?? item['vault_id'];
    if (typeof vaultId === 'string' && locked.has(vaultId)) {
      hidden = true;
    } else {
      visible.push(item);
    }
  }
  return { items: visible, hiddenReason: hidden ? 'locked_key_vault' : null };
}

export async function getSessionVaultVisibility(
  db: SqlDatabase,
  userId: string,
  jti: string | null | undefined,
): Promise<SessionVaultVisibility> {
  const vaultRows = await db
    .prepare(
      `SELECT vault_id, purged_at
       FROM user_key_vault
       WHERE user_id = ?
       ORDER BY CASE WHEN purged_at IS NULL THEN 0 ELSE 1 END, purged_at DESC`,
    )
    .bind(userId)
    .all<{ vault_id: string; purged_at: number | null }>();
  let unlockedVaultIds: string[] = [];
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
    unlockedVaultIds = parseUnlockedVaultIds(sessionRow?.unlocked_vault_ids);
  }
  const unlocked = new Set(unlockedVaultIds);
  const vaults = vaultRows.results ?? [];
  const activeVaultId = vaults.find((vault) => vault.purged_at === null)?.vault_id ?? null;
  const lockedVaultIds = vaults
    .filter((vault) => vault.purged_at !== null && !unlocked.has(vault.vault_id))
    .map((vault) => vault.vault_id);
  return { activeVaultId, lockedVaultIds, unlockedVaultIds };
}
