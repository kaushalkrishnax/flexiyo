export interface AuthUserByUsername {
  id: string;
  profileId: string;
  username: string;
  passwordHash: string;
  email: string | null;
  createdAt: number;
  deactivatedAt: number | null;
}

export interface AuthUserSummary {
  id: string;
  profileId: string | null;
  username: string | null;
  email: string | null;
  createdAt: number;
}

export interface AuthProfileSummary {
  id: string;
  username: string;
  name: string | null;
  avatar_url: string | null;
  banner_url: string | null;
  bio_work: string | null;
  bio_text: string | null;
  profile_number: number;
  profile_type: string;
  is_private: boolean;
  followers_count: number;
  following_count: number;
  created_at: number;
  updated_at: number;
}

export interface AuthExistingUser {
  id: string;
  email: string | null;
  googleId: string | null;
}

export interface AuthVaultSummary {
  hasKeyVault: boolean;
  hasPassword: boolean;
  emails: Array<{ type: 'primary' | 'recovery'; email: string; verified: boolean }> | null;
  vaultVersion: number | null;
  primary_vault_id: string | null;
}

export interface EmailVerificationRecord {
  codeHash: string;
  email: string;
  expiresAt: number;
  attempts: number;
}

export interface AuthRepository {
  usernameExists(username: string): Promise<boolean>;
  createAccountWithPrimaryProfile(params: {
    userId: string;
    profileId: string;
    username: string;
    passwordHash: string;
    email?: string | null;
    googleId?: string | null;
    name?: string | null;
    nowSec: number;
  }): Promise<void>;
  findByUsername(username: string): Promise<AuthUserByUsername | null>;
  findByIdentifier(identifier: string): Promise<AuthUserByUsername | null>;
  reactivateProfile(profileId: string, nowSec: number): Promise<void>;
  revokeToken(jti: string, userId: string, expiresAt: number): Promise<void>;
  findMe(userId: string): Promise<AuthUserSummary | null>;
  listProfiles(userId: string): Promise<AuthProfileSummary[]>;
  findPasswordHash(userId: string): Promise<string | null>;
  findVaultSummary(userId: string): Promise<AuthVaultSummary>;
  findByGoogleId(googleId: string): Promise<AuthExistingUser | null>;
  findByEmail(email: string): Promise<AuthExistingUser | null>;
  updateUserFields(
    userId: string,
    updates: { email?: string; googleId?: string },
  ): Promise<void>;
  findPrimaryProfile(
    userId: string,
  ): Promise<{ id: string; username: string; deactivatedAt: number | null } | null>;
  createProfile(params: {
    profileId: string;
    userId: string;
    username: string;
    name: string | null;
    nowSec: number;
  }): Promise<void>;
  upsertVerificationCode(params: {
    id: string;
    userId: string;
    email: string;
    codeHash: string;
    expiresAt: number;
    nowSec: number;
    dayWindowSec: number;
    dailyLimit: number;
  }): Promise<boolean>;
  findVerificationCode(userId: string): Promise<EmailVerificationRecord | null>;
  deleteVerificationCode(userId: string): Promise<void>;
  incrementVerificationAttempts(userId: string): Promise<void>;
}
