import type {
  OtherDeviceDto,
  VaultOtpPurpose,
  VaultRecord,
  WrappedKeyRecord,
  WrappedKeyScope,
} from './key-vault.types.js';

export interface WrappedKeyUpsertEntry {
  id: string;
  scopeType: WrappedKeyScope;
  scopeId: string;
  epoch: number;
  wrappedKey: string;
  cipherAlgo: string;
}

export interface VaultOtpChallengeRecord {
  userId: string;
  purpose: VaultOtpPurpose;
  codeHash: string;
  attempts: number;
  lastSentAt: number;
  expiresAt: number;
}

export interface VaultPepperTicketRecord {
  ticketHash: string;
  userId: string;
  perUserPepperEnc: string;
  serverKekVersion: number;
  expiresAt: number;
  consumedAt: number | null;
}

export interface VaultUserAuthInfo {
  email: string | null;
  recoveryEmail: string | null;
  recoveryEmailVerified: boolean;
  passwordHash: string;
}

export interface VaultIdentityKeyRecord {
  userId: string;
  vaultId: string;
  publicKey: string;
  privateKeyEnvelope: string;
  createdAt: number;
  updatedAt: number;
}

export interface KeyVaultRepository {
  getVault(userId: string): Promise<VaultRecord | null>;
  getVaultById(userId: string, vaultId: string): Promise<VaultRecord | null>;
  listVaults(userId: string): Promise<VaultRecord[]>;
  hasVault(userId: string): Promise<boolean>;
  getIdentityKey(userId: string, vaultId: string): Promise<VaultIdentityKeyRecord | null>;
  createIdentityKey(
    identityKey: Omit<VaultIdentityKeyRecord, 'createdAt' | 'updatedAt'>,
    nowSec: number,
  ): Promise<boolean>;
  getUserAuthInfo(userId: string): Promise<VaultUserAuthInfo | null>;
  initializeVaultAtomic(params: {
    vault: VaultRecord;
    identityKey?: Omit<VaultIdentityKeyRecord, 'createdAt' | 'updatedAt'>;
    wrappedKeys: WrappedKeyUpsertEntry[];
  }): Promise<boolean>;
  deleteOlderVault(userId: string, vaultId: string): Promise<boolean>;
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
    vaultId: string;
    expectedVersion: number;
    encryptedMk: string;
    salt: string;
    kdfAlgo: string;
    kdfParamsJson: string;
    cipherAlgo: string;
    updatedAt: number;
  }): Promise<VaultRecord | null>;
  getOtpChallenge(userId: string, purpose: VaultOtpPurpose): Promise<VaultOtpChallengeRecord | null>;
  upsertOtpChallenge(challenge: VaultOtpChallengeRecord): Promise<void>;
  incrementOtpAttempts(userId: string, purpose: VaultOtpPurpose): Promise<void>;
  deleteOtpChallenge(userId: string, purpose: VaultOtpPurpose): Promise<void>;
  storeOtpToken(params: {
    tokenHash: string;
    userId: string;
    purpose: VaultOtpPurpose;
    expiresAt: number;
    createdAt: number;
  }): Promise<void>;
  consumeOtpToken(params: {
    tokenHash: string;
    userId: string;
    purpose: VaultOtpPurpose;
    allowUnifiedKeyVault?: boolean;
    nowSec: number;
  }): Promise<boolean>;
  storePepperTicket(params: {
    ticketHash: string;
    userId: string;
    perUserPepperEnc: string;
    serverKekVersion: number;
    expiresAt: number;
    createdAt: number;
  }): Promise<void>;
  consumePepperTicket(params: {
    ticketHash: string;
    userId: string;
    nowSec: number;
  }): Promise<VaultPepperTicketRecord | null>;
  commitRecoveryWrapper(params: {
    userId: string;
    recoveryBlob: string;
    recoverySalt: string;
    recoveryKdfAlgo: string;
    recoveryKdfParamsJson: string;
    recoveryCipherAlgo: string;
    perUserPepperEnc: string;
    serverKekVersion: number;
    updatedAt: number;
  }): Promise<VaultRecord | null>;
  disableServerRecovery(userId: string, updatedAt: number): Promise<VaultRecord | null>;
  recordRecoveryFailure(params: {
    userId: string;
    maxAttempts: number;
    lockSeconds: number;
    nowSec: number;
  }): Promise<{ attempts: number; lockedUntil: number | null }>;
  resetRecoveryFailures(userId: string): Promise<void>;
  markRecoveryNeedsRewrap(userId: string, updatedAt: number): Promise<void>;
  resetVaultAtomic(params: {
    vault: VaultRecord;
    identityKey: Omit<VaultIdentityKeyRecord, 'createdAt' | 'updatedAt'>;
    nowSec: number;
  }): Promise<{ vault: VaultRecord; deletedOldestVaultId: string | null }>;
  getUnlockedVaultIds(userId: string, currentJti: string): Promise<string[]>;
  appendUnlockedVaultId(userId: string, currentJti: string, vaultId: string): Promise<string[]>;
  listOtherActiveDevices(userId: string, currentJti: string): Promise<OtherDeviceDto[]>;
  checkAndIncrementRateLimit(params: {
    rateKey: string;
    limit: number;
    windowSeconds: number;
    lockSeconds: number;
    nowSec: number;
  }): Promise<{ allowed: boolean; lockedUntil: number | null }>;
}
