import { getRequestContainer } from '../container.js';
import { createSqlDatabase } from '../core/db.js';
import type { DeviceRow, DeviceStatus, Env } from '../types.js';

export const INSTALLATION_HEADER = 'X-Installation-Id';

export async function resolveRequestDevice(
  request: Request,
  env: Env,
  userId: string,
): Promise<DeviceRow | null> {
  const reqRecord = request as unknown as Record<string, unknown>;
  if ('_resolvedDevice' in reqRecord) {
    return (reqRecord['_resolvedDevice'] as DeviceRow | null) ?? null;
  }
  const installationId = request.headers.get(INSTALLATION_HEADER);
  if (!installationId) return null;
  const { db } = getRequestContainer(request, env);
  const device = await db.prepare(
    `SELECT * FROM user_sessions WHERE user_id = ? AND installation_id = ?`,
  )
    .bind(userId, installationId)
    .first<DeviceRow>();
  reqRecord['_resolvedDevice'] = device ?? null;
  return device ?? null;
}

export function isActiveV2Device(
  device: DeviceRow | null,
): device is DeviceRow & { identity_public_key: string } {
  return Boolean(
    device && device.status === 'active' && device.identity_public_key,
  );
}

export async function deviceIdsFor(
  env: Env,
  userId: string,
  statuses: DeviceStatus[],
): Promise<number[]> {
  const db = createSqlDatabase(env);
  const placeholders = statuses.map(() => '?').join(', ');
  const rows = await db.prepare(
    `SELECT id FROM user_sessions WHERE user_id = ? AND status IN (${placeholders}) AND identity_public_key IS NOT NULL ORDER BY id`,
  )
    .bind(userId, ...statuses)
    .all<{ id: number }>();
  return rows.results.map((r) => r.id);
}
