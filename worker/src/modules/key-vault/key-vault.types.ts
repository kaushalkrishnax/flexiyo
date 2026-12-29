export type WrappedKeyScope = 'chat_epoch' | 'flick' | 'media' | 'private_feed';
export type VaultOtpPurpose = 'change' | 'recover' | 'reset' | 'toggle_recovery';

export interface VaultRecord {
  userId: string;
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

export interface VaultDto {
  userId: string;
  version: number;
  encryptedMk: string;
  salt: string;
  kdfAlgo: string;
  kdfParams: Record<string, unknown>;
  cipherAlgo: string;
  serverRecoveryEnabled: boolean;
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

export function toVaultDto(record: VaultRecord): VaultDto {
  return {
    userId: record.userId,
    version: record.version,
    encryptedMk: record.encryptedMk,
    salt: record.salt,
    kdfAlgo: record.kdfAlgo,
    kdfParams: parseKdfParams(record.kdfParamsJson),
    cipherAlgo: record.cipherAlgo,
    serverRecoveryEnabled: record.serverRecoveryEnabled,
    recoveryNeedsRewrap: record.recoveryNeedsRewrap,
    recoveryUpdatedAt: record.recoveryUpdatedAt,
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
