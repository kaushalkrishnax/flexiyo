import type { VaultRecord, WrappedKeyRecord, WrappedKeyScope } from './key-vault.types.js';

export interface WrappedKeyUpsertEntry {
  id: string;
  scopeType: WrappedKeyScope;
  scopeId: string;
  epoch: number;
  wrappedKey: string;
  cipherAlgo: string;
}

export interface KeyVaultRepository {
  getVault(userId: string): Promise<VaultRecord | null>;
  hasVault(userId: string): Promise<boolean>;
  initializeVaultAtomic(params: {
    vault: VaultRecord;
    wrappedKeys: WrappedKeyUpsertEntry[];
  }): Promise<boolean>;
  upsertWrappedKeys(
    userId: string,
    entries: WrappedKeyUpsertEntry[],
    nowSec: number,
  ): Promise<void>;
  listWrappedKeys(params: {
    userId: string;
    scopeType?: WrappedKeyScope;
    cursorCreatedAt?: number;
    cursorId?: string;
    limit: number;
  }): Promise<WrappedKeyRecord[]>;
  updatePassphraseOptimistic(params: {
    userId: string;
    expectedVersion: number;
    encryptedMk: string;
    salt: string;
    kdfAlgo: string;
    kdfParamsJson: string;
    cipherAlgo: string;
    updatedAt: number;
  }): Promise<VaultRecord | null>;
}
