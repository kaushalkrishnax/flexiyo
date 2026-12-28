import { runBatched, type SqlDatabase, type SqlStatement } from '../../core/db.js';
import type { KeyVaultRepository, WrappedKeyUpsertEntry } from './key-vault.repository.interface.js';
import type { VaultRecord, WrappedKeyRecord, WrappedKeyScope } from './key-vault.types.js';

interface VaultRowRaw {
  user_id: string;
  version: number;
  encrypted_mk: string;
  salt: string;
  kdf_algo: string;
  kdf_params_json: string;
  cipher_algo: string;
  created_at: number;
  updated_at: number;
}

interface WrappedKeyRowRaw {
  id: string;
  user_id: string;
  scope_type: WrappedKeyScope;
  scope_id: string;
  epoch: number;
  wrapped_key: string;
  cipher_algo: string;
  created_at: number;
}

function mapVaultRow(row: VaultRowRaw): VaultRecord {
  return {
    userId: row.user_id,
    version: row.version,
    encryptedMk: row.encrypted_mk,
    salt: row.salt,
    kdfAlgo: row.kdf_algo,
    kdfParamsJson: row.kdf_params_json,
    cipherAlgo: row.cipher_algo,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

function mapWrappedKeyRow(row: WrappedKeyRowRaw): WrappedKeyRecord {
  return {
    id: row.id,
    userId: row.user_id,
    scopeType: row.scope_type,
    scopeId: row.scope_id,
    epoch: row.epoch,
    wrappedKey: row.wrapped_key,
    cipherAlgo: row.cipher_algo,
    createdAt: row.created_at,
  };
}

export class KeyVaultTursoRepository implements KeyVaultRepository {
  constructor(private readonly db: SqlDatabase) {}

  async getVault(userId: string): Promise<VaultRecord | null> {
    const row = await this.db
      .prepare('SELECT * FROM user_key_vault WHERE user_id = ? LIMIT 1')
      .bind(userId)
      .first<VaultRowRaw>();
    return row ? mapVaultRow(row) : null;
  }

  async hasVault(userId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT 1 AS ok FROM user_key_vault WHERE user_id = ? LIMIT 1')
      .bind(userId)
      .first<{ ok: number }>();
    return row != null;
  }

  async initializeVaultAtomic(params: {
    vault: VaultRecord;
    wrappedKeys: WrappedKeyUpsertEntry[];
  }): Promise<boolean> {
    const statements: SqlStatement[] = [
      this.db
        .prepare(
          `INSERT OR IGNORE INTO user_key_vault (
             user_id, version, encrypted_mk, salt, kdf_algo,
             kdf_params_json, cipher_algo, created_at, updated_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(
          params.vault.userId,
          params.vault.version,
          params.vault.encryptedMk,
          params.vault.salt,
          params.vault.kdfAlgo,
          params.vault.kdfParamsJson,
          params.vault.cipherAlgo,
          params.vault.createdAt,
          params.vault.updatedAt,
        ),
    ];

    const results = await this.db.batch(statements);
    const inserted = (results[0]?.meta?.changes ?? 0) === 1;
    if (!inserted) return false;

    if (params.wrappedKeys.length > 0) {
      await this.upsertWrappedKeys(
        params.vault.userId,
        params.wrappedKeys,
        params.vault.createdAt,
      );
    }
    return true;
  }

  async upsertWrappedKeys(
    userId: string,
    entries: WrappedKeyUpsertEntry[],
    nowSec: number,
  ): Promise<void> {
    if (entries.length === 0) return;
    const statements = entries.map((entry) =>
      this.db
        .prepare(
          `INSERT INTO user_wrapped_keys (
             id, user_id, scope_type, scope_id, epoch, wrapped_key, cipher_algo, created_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(user_id, scope_type, scope_id, epoch) DO UPDATE SET
             wrapped_key = excluded.wrapped_key,
             cipher_algo = excluded.cipher_algo`,
        )
        .bind(
          entry.id,
          userId,
          entry.scopeType,
          entry.scopeId,
          entry.epoch,
          entry.wrappedKey,
          entry.cipherAlgo,
          nowSec,
        ),
    );
    await runBatched(this.db, statements, 50);
  }

  async listWrappedKeys(params: {
    userId: string;
    scopeType?: WrappedKeyScope;
    cursorCreatedAt?: number;
    cursorId?: string;
    limit: number;
  }): Promise<WrappedKeyRecord[]> {
    const clauses: string[] = ['user_id = ?'];
    const binds: Array<string | number> = [params.userId];
    if (params.scopeType) {
      clauses.push('scope_type = ?');
      binds.push(params.scopeType);
    }
    if (params.cursorCreatedAt !== undefined && params.cursorId !== undefined) {
      clauses.push('(created_at > ? OR (created_at = ? AND id > ?))');
      binds.push(params.cursorCreatedAt, params.cursorCreatedAt, params.cursorId);
    }
    binds.push(params.limit);
    const rs = await this.db
      .prepare(
        `SELECT * FROM user_wrapped_keys
         WHERE ${clauses.join(' AND ')}
         ORDER BY created_at ASC, id ASC
         LIMIT ?`,
      )
      .bind(...binds)
      .all<WrappedKeyRowRaw>();
    return (rs.results ?? []).map(mapWrappedKeyRow);
  }

  async updatePassphraseOptimistic(params: {
    userId: string;
    expectedVersion: number;
    encryptedMk: string;
    salt: string;
    kdfAlgo: string;
    kdfParamsJson: string;
    cipherAlgo: string;
    updatedAt: number;
  }): Promise<VaultRecord | null> {
    const row = await this.db
      .prepare(
        `UPDATE user_key_vault
         SET version = version + 1,
             encrypted_mk = ?,
             salt = ?,
             kdf_algo = ?,
             kdf_params_json = ?,
             cipher_algo = ?,
             updated_at = ?
         WHERE user_id = ? AND version = ?
         RETURNING *`,
      )
      .bind(
        params.encryptedMk,
        params.salt,
        params.kdfAlgo,
        params.kdfParamsJson,
        params.cipherAlgo,
        params.updatedAt,
        params.userId,
        params.expectedVersion,
      )
      .first<VaultRowRaw>();
    return row ? mapVaultRow(row) : null;
  }
}
