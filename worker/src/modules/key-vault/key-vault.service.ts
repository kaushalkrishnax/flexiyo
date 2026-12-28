import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import type { CursorPage } from '../../core/pagination.js';
import { generateId } from '../../ports/crypto.port.js';
import type {
  ChangePassphraseInput,
  InitializeVaultInput,
  WrappedKeyItemInput,
} from './key-vault.dto.js';
import type { KeyVaultRepository } from './key-vault.repository.interface.js';
import {
  toVaultDto,
  toWrappedKeyDto,
  type VaultDto,
  type WrappedKeyDto,
  type WrappedKeyScope,
} from './key-vault.types.js';

function normalizeKdfParamsJson(
  kdfParams?: Record<string, unknown> | string,
  kdfParamsJson?: string,
): string {
  const raw = kdfParamsJson ?? kdfParams;
  if (typeof raw === 'string') {
    let parsed: unknown;
    try {
      parsed = JSON.parse(raw);
    } catch {
      throw new AppError('INVALID_KDF_PARAMS', 'kdfParams must be valid JSON', 400, {
        legacyBody: { code: 'INVALID_KDF_PARAMS', error: 'kdfParams must be valid JSON' },
      });
    }
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      throw new AppError('INVALID_KDF_PARAMS', 'kdfParams must be a JSON object', 400, {
        legacyBody: { code: 'INVALID_KDF_PARAMS', error: 'kdfParams must be a JSON object' },
      });
    }
    return JSON.stringify(parsed);
  }
  if (raw && typeof raw === 'object' && !Array.isArray(raw)) {
    return JSON.stringify(raw);
  }
  throw new AppError('INVALID_KDF_PARAMS', 'kdfParams is required', 400, {
    legacyBody: { code: 'INVALID_KDF_PARAMS', error: 'kdfParams is required' },
  });
}

function encodeCursor(createdAt: number, id: string): string {
  return `${createdAt}:${id}`;
}

function decodeCursor(raw?: string | null): { createdAt: number; id: string } | null {
  if (!raw) return null;
  const idx = raw.indexOf(':');
  if (idx <= 0) return null;
  const ts = Number(raw.slice(0, idx));
  const id = raw.slice(idx + 1);
  if (!Number.isInteger(ts) || ts < 0 || id.length === 0) return null;
  return { createdAt: ts, id };
}

export class KeyVaultService {
  constructor(
    private readonly repo: KeyVaultRepository,
    private readonly clock: Clock,
  ) {}

  async getVault(userId: string): Promise<VaultDto> {
    const vault = await this.repo.getVault(userId);
    if (!vault) {
      throw new AppError('VAULT_NOT_FOUND', 'Key vault not found', 404, {
        legacyBody: { code: 'VAULT_NOT_FOUND', error: 'Key vault not found' },
      });
    }
    return toVaultDto(vault);
  }

  async hasVault(userId: string): Promise<boolean> {
    return this.repo.hasVault(userId);
  }

  async initializeVault(userId: string, input: InitializeVaultInput): Promise<VaultDto> {
    const kdfParamsJson = normalizeKdfParamsJson(input.kdfParams, input.kdfParamsJson);
    const nowSec = this.clock.nowSeconds();
    const vault = {
      userId,
      version: 1,
      encryptedMk: input.encryptedMk,
      salt: input.salt,
      kdfAlgo: input.kdfAlgo,
      kdfParamsJson,
      cipherAlgo: input.cipherAlgo,
      createdAt: nowSec,
      updatedAt: nowSec,
    };
    const wrappedKeys = (input.wrappedKeys ?? []).map((item) => ({
      id: generateId(),
      scopeType: item.scopeType,
      scopeId: item.scopeId,
      epoch: item.epoch,
      wrappedKey: item.wrappedKey,
      cipherAlgo: item.cipherAlgo,
    }));

    const inserted = await this.repo.initializeVaultAtomic({ vault, wrappedKeys });
    if (!inserted) {
      throw new AppError('VAULT_EXISTS', 'Key vault already exists', 409, {
        legacyBody: { code: 'VAULT_EXISTS', error: 'Key vault already exists' },
      });
    }
    return toVaultDto(vault);
  }

  async upsertWrappedKeys(
    userId: string,
    items: WrappedKeyItemInput[],
  ): Promise<{ upserted: number }> {
    const exists = await this.repo.hasVault(userId);
    if (!exists) {
      throw new AppError('VAULT_NOT_FOUND', 'Initialize key vault first', 404, {
        legacyBody: { code: 'VAULT_NOT_FOUND', error: 'Initialize key vault first' },
      });
    }
    const entries = items.map((item) => ({
      id: generateId(),
      scopeType: item.scopeType,
      scopeId: item.scopeId,
      epoch: item.epoch,
      wrappedKey: item.wrappedKey,
      cipherAlgo: item.cipherAlgo,
    }));
    await this.repo.upsertWrappedKeys(userId, entries, this.clock.nowSeconds());
    return { upserted: entries.length };
  }

  async listWrappedKeys(params: {
    userId: string;
    scopeType?: WrappedKeyScope;
    cursor?: string | null;
    limit?: number;
  }): Promise<CursorPage<WrappedKeyDto>> {
    const limit = Math.min(Math.max(1, params.limit ?? 100), 500);
    const decoded = decodeCursor(params.cursor);
    const rows = await this.repo.listWrappedKeys({
      userId: params.userId,
      scopeType: params.scopeType,
      cursorCreatedAt: decoded?.createdAt,
      cursorId: decoded?.id,
      limit: limit + 1,
    });
    const hasNextPage = rows.length > limit;
    const pageRows = hasNextPage ? rows.slice(0, limit) : rows;
    const last = pageRows[pageRows.length - 1];
    return {
      items: pageRows.map(toWrappedKeyDto),
      nextCursor: hasNextPage && last ? encodeCursor(last.createdAt, last.id) : null,
      hasNextPage,
    };
  }

  async changePassphrase(userId: string, input: ChangePassphraseInput): Promise<VaultDto> {
    const existing = await this.repo.getVault(userId);
    if (!existing) {
      throw new AppError('VAULT_NOT_FOUND', 'Key vault not found', 404, {
        legacyBody: { code: 'VAULT_NOT_FOUND', error: 'Key vault not found' },
      });
    }
    const kdfParamsJson = normalizeKdfParamsJson(input.kdfParams, input.kdfParamsJson);
    const updated = await this.repo.updatePassphraseOptimistic({
      userId,
      expectedVersion: input.expectedVersion,
      encryptedMk: input.encryptedMk,
      salt: input.salt,
      kdfAlgo: input.kdfAlgo,
      kdfParamsJson,
      cipherAlgo: input.cipherAlgo,
      updatedAt: this.clock.nowSeconds(),
    });
    if (!updated) {
      throw new AppError('VAULT_VERSION_CONFLICT', 'Vault version conflict', 409, {
        legacyBody: {
          code: 'VAULT_VERSION_CONFLICT',
          error: 'Vault version conflict',
          currentVersion: existing.version,
        },
      });
    }
    return toVaultDto(updated);
  }
}
