import type {
  AccountProfileRow,
  AccountRecord,
  AccountSessionRow,
} from './accounts.types.js';

export interface AccountsRepository {
  findAccount(userId: string): Promise<AccountRecord | null>;
  findCurrentSessionId(
    userId: string,
    installationId: string,
    jti?: string,
  ): Promise<number | null>;
  listActiveSessions(userId: string): Promise<AccountSessionRow[]>;
  touchSessionLastSeen(sessionId: number): Promise<void>;
  listProfilesWithMountState(userId: string, sessionId: number): Promise<AccountProfileRow[]>;
  findDetails(userId: string): Promise<{
    id: string;
    email: string | null;
    accountName: string | null;
    dob: string | null;
  } | null>;
  updateDetails(userId: string, accountName: string | null, dob: string | null): Promise<void>;
  updateRecoveryEmail(userId: string, recoveryEmail: string | null): Promise<void>;
  findEmails(userId: string): Promise<{
    email: string | null;
    recoveryEmail: string | null;
    recoveryEmailVerified: number;
  } | null>;
  findUserByIdentifier(identifier: string): Promise<{
    id: string;
    email: string | null;
    recoveryEmail: string | null;
    recoveryEmailVerified: number;
  } | null>;
  findPasswordHash(userId: string): Promise<string | null>;
  emailUsedByOther(emailLower: string, excludeUserId: string): Promise<boolean>;
  setVerifiedRecoveryEmail(userId: string, email: string): Promise<void>;
  setVerifiedPrimaryEmail(userId: string, emailLower: string): Promise<void>;
  savePasswordOtp(userId: string, tokenHash: string, expiresAt: number): Promise<void>;
  findPasswordOtp(userId: string): Promise<{
    tokenHash: string | null;
    expiresAt: number | null;
  } | null>;
  changePasswordAndRevokeOthers(params: {
    userId: string;
    newPasswordHash: string;
    currentJti: string;
    nowSec: number;
  }): Promise<number>;
  exportAccountData(userId: string): Promise<{
    account: Record<string, unknown> | null;
    profiles: Array<Record<string, unknown>>;
    followers: unknown[];
    following: unknown[];
    sessions: unknown[];
  }>;
  setDataResetScheduledAt(userId: string, scheduledAt: number | null): Promise<void>;
  setDeletionScheduledAt(userId: string, scheduledAt: number | null): Promise<void>;
  findSessionForRevoke(
    userId: string,
    sessionId: number,
  ): Promise<{ id: number; jti: string | null } | null>;
  revokeSession(userId: string, sessionId: number, jti: string | null, nowSec: number): Promise<void>;
}
