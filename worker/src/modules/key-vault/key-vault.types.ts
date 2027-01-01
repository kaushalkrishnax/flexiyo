export type WrappedKeyScope = 'chat_epoch' | 'group_epoch' | 'flick' | 'media' | 'private_feed';
export type VaultOtpPurpose =
  | 'change'
  | 'recover'
  | 'reset'
  | 'toggle_recovery'
  | 'delete'
  | 'key_vault';

export interface VaultRecord {
  vaultId: string;
  userId: string;
  purgedAt: number | null;
  version: number;
  encryptedMk: string;
  salt: string;
  kdfAlgo: string;
  kdfParamsJson: string;
  cipherAlgo: string;
  serverRecoveryEnabled: boolean;
  recoveryBlob: string | null;
  recoverySalt: string | null;
  recoveryKdfAlgo: string | null;
  recoveryKdfParamsJson: string | null;
  recoveryCipherAlgo: string | null;
  perUserPepperEnc: string | null;
  serverKekVersion: number | null;
  recoveryUpdatedAt: number | null;
  recoveryFailedAttempts: number;
  recoveryLockedUntil: number | null;
  recoveryNeedsRewrap: boolean;
  createdAt: number;
  updatedAt: number;
}

export interface KeyVaultOverviewItem {
  vaultId: string;
  purgedAt: number | null;
  version: number;
  encryptedMk: string;
  salt: string;
  kdfAlgo: string;
  kdfParamsJson: string;
  kdfParams: Record<string, unknown>;
  cipherAlgo: string;
  createdAt: number;
  updatedAt: number;
}

export interface VaultDto {
  vaultId: string;
  primary_vault_id: string | null;
  userId: string;
  purgedAt: number | null;
  version: number;
  encryptedMk: string;
  salt: string;
  kdfAlgo: string;
  kdfParams: Record<string, unknown>;
  kdfParamsJson: string;
  cipherAlgo: string;
  serverRecoveryEnabled: boolean;
  isServerRecoveryEnabled: boolean;
  recoveryNeedsRewrap: boolean;
  recoveryUpdatedAt: number | null;
  createdAt: number;
  updatedAt: number;
}

export interface OtherDeviceDto {
  sessionId: number;
  deviceName: string | null;
  platform: string | null;
  browserOrAppVersion: string | null;
  lastActiveAt: number | null;
  createdAt: number;
}

export interface WrappedKeyRecord {
  id: string;
  userId: string;
  scopeType: WrappedKeyScope;
  scopeId: string;
  epoch: number;
  wrappedKey: string;
  cipherAlgo: string;
  createdAt: number;
}

export interface WrappedKeyDto {
  id: string;
  scopeType: WrappedKeyScope;
  scopeId: string;
  epoch: number;
  wrappedKey: string;
  cipherAlgo: string;
  createdAt: number;
}

export function parseKdfParams(raw: string): Record<string, unknown> {
  try {
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed)
      ? (parsed as Record<string, unknown>)
      : {};
  } catch {
    return {};
  }
}

export function toVaultDto(record: VaultRecord, primaryVaultId?: string | null): VaultDto {
  const resolvedPrimary =
    primaryVaultId !== undefined ? primaryVaultId : record.purgedAt === null ? record.vaultId : null;
  return {
    vaultId: record.vaultId,
    primary_vault_id: resolvedPrimary,
    userId: record.userId,
    purgedAt: record.purgedAt,
    version: record.version,
    encryptedMk: record.encryptedMk,
    salt: record.salt,
    kdfAlgo: record.kdfAlgo,
    kdfParams: parseKdfParams(record.kdfParamsJson),
    kdfParamsJson: record.kdfParamsJson,
    cipherAlgo: record.cipherAlgo,
    serverRecoveryEnabled: record.serverRecoveryEnabled,
    isServerRecoveryEnabled: record.serverRecoveryEnabled,
    recoveryNeedsRewrap: record.recoveryNeedsRewrap,
    recoveryUpdatedAt: record.recoveryUpdatedAt,
    createdAt: record.createdAt,
    updatedAt: record.updatedAt,
  };
}

export function toKeyVaultOverviewItem(record: VaultRecord): KeyVaultOverviewItem {
  return {
    vaultId: record.vaultId,
    purgedAt: record.purgedAt,
    version: record.version,
    encryptedMk: record.encryptedMk,
    salt: record.salt,
    kdfAlgo: record.kdfAlgo,
    kdfParamsJson: record.kdfParamsJson,
    kdfParams: parseKdfParams(record.kdfParamsJson),
    cipherAlgo: record.cipherAlgo,
    createdAt: record.createdAt,
    updatedAt: record.updatedAt,
  };
}

export function toWrappedKeyDto(record: WrappedKeyRecord): WrappedKeyDto {
  return {
    id: record.id,
    scopeType: record.scopeType,
    scopeId: record.scopeId,
    epoch: record.epoch,
    wrappedKey: record.wrappedKey,
    cipherAlgo: record.cipherAlgo,
    createdAt: record.createdAt,
  };
}
