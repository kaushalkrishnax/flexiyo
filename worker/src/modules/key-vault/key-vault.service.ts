import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import type { CursorPage } from '../../core/pagination.js';
import {
  base64urlEncode,
  generateId,
  generateNumericCode,
  generateRandomToken,
  sha256Hex,
  timingSafeEqualString,
  verifyPassword,
} from '../../ports/crypto.port.js';
import type { MailPort } from '../../ports/mail.port.js';
import type { PepperCipherPort } from '../../ports/pepper-cipher.port.js';
import type { RealtimePort } from '../../ports/realtime.port.js';
import type {
  ChangePassphraseInput,
  CommitRecoveryInput,
  DisableRecoveryInput,
  InitializeVaultInput,
  PrepareRecoveryInput,
  RecoverPassphraseInput,
  ResetVaultInput,
  UnlockRecoveryInput,
  WrappedKeyItemInput,
} from './key-vault.dto.js';
import type { KeyVaultRepository } from './key-vault.repository.interface.js';
import {
  parseKdfParams,
  toKeyVaultOverviewItem,
  toVaultDto,
  toWrappedKeyDto,
  type KeyVaultOverviewItem,
  type OtherDeviceDto,
  type VaultDto,
  type VaultOtpPurpose,
  type WrappedKeyDto,
  type WrappedKeyScope,
} from './key-vault.types.js';

const OTP_TTL_SECONDS = 10 * 60;
const OTP_COOLDOWN_SECONDS = 60;
const OTP_MAX_ATTEMPTS = 5;
const OTP_TOKEN_TTL_SECONDS = 10 * 60;
const PEPPER_TICKET_TTL_SECONDS = 10 * 60;
const RECOVERY_MAX_FAILED_ATTEMPTS = 5;
const RECOVERY_LOCK_SECONDS = 15 * 60;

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

function purposeLabel(purpose: VaultOtpPurpose): string {
  switch (purpose) {
    case 'change':
    case 'key_vault':
      return 'manage your Key Vault';
    case 'delete':
      return 'delete an older Key Vault';
    case 'recover':
      return 'recover your Key Vault';
    case 'reset':
      return 'replace your Key Vault';
    case 'toggle_recovery':
      return 'update Server Recovery settings';
  }
}

export class KeyVaultService {
  constructor(
    private readonly repo: KeyVaultRepository,
    private readonly pepperCipher: PepperCipherPort,
    private readonly mail: MailPort,
    private readonly realtime: RealtimePort,
    private readonly clock: Clock,
  ) {}

  async getVault(
    userId: string,
    currentJti?: string,
  ): Promise<
    VaultDto & {
      keyVaults: KeyVaultOverviewItem[];
      hasPassword: boolean;
      unlockedVaultIds: string[];
      emails: Array<{ type: 'primary' | 'recovery'; email: string; verified: boolean }> | null;
    }
  > {
    const [records, authInfo, unlockedVaultIds] = await Promise.all([
      this.repo.listVaults(userId),
      this.repo.getUserAuthInfo(userId),
      currentJti ? this.repo.getUnlockedVaultIds(userId, currentJti) : Promise.resolve([]),
    ]);
    const vault = records.find((record) => record.purgedAt === null) ?? null;
    if (!vault) {
      throw new AppError('VAULT_NOT_FOUND', 'Key vault not found', 404, {
        legacyBody: { code: 'VAULT_NOT_FOUND', error: 'Key vault not found' },
      });
    }
    const hasPassword = Boolean(authInfo?.passwordHash && authInfo.passwordHash.length > 0);
    const emails = authInfo
      ? [
          ...(authInfo.email?.trim()
            ? [{ type: 'primary' as const, email: authInfo.email.trim(), verified: true }]
            : []),
          ...(authInfo.recoveryEmail?.trim()
            ? [{
                type: 'recovery' as const,
                email: authInfo.recoveryEmail.trim(),
                verified: authInfo.recoveryEmailVerified,
              }]
            : []),
        ]
      : [];
    return {
      ...toVaultDto(vault, vault.vaultId),
      keyVaults: records.map(toKeyVaultOverviewItem),
      serverRecoveryEnabled: vault.serverRecoveryEnabled,
      hasPassword,
      unlockedVaultIds,
      emails: emails.length > 0 ? emails : null,
    };
  }

  async hasVault(userId: string): Promise<boolean> {
    return this.repo.hasVault(userId);
  }

  async getIdentityKey(userId: string, vaultId: string) {
    const identityKey = await this.repo.getIdentityKey(userId, vaultId);
    if (!identityKey) {
      throw new AppError('IDENTITY_KEY_NOT_FOUND', 'Key Vault identity not found', 404);
    }
    return identityKey;
  }

  async createIdentityKey(
    userId: string,
    input: { vaultId: string; identityPublicKey: string; privateKeyEnvelope: string },
  ) {
    const vault = await this.repo.getVault(userId);
    if (!vault || vault.vaultId !== input.vaultId) {
      throw new AppError('ACTIVE_VAULT_REQUIRED', 'Identity keys can only be created for the active vault', 409);
    }
    const existing = await this.repo.getIdentityKey(userId, input.vaultId);
    if (existing) return { created: false, identityKey: existing };
    const nowSec = this.clock.nowSeconds();
    const created = await this.repo.createIdentityKey(
      {
        userId,
        vaultId: input.vaultId,
        publicKey: input.identityPublicKey,
        privateKeyEnvelope: input.privateKeyEnvelope,
      },
      nowSec,
    );
    const identityKey = await this.repo.getIdentityKey(userId, input.vaultId);
    if (!identityKey) {
      throw new AppError('ACTIVE_VAULT_REQUIRED', 'Could not store Key Vault identity', 409);
    }
    return { created, identityKey };
  }

  async listVaults(
    userId: string,
    currentJti?: string,
  ): Promise<{
    primary_vault_id: string | null;
    vaults: VaultDto[];
    keyVaults: KeyVaultOverviewItem[];
    serverRecoveryEnabled: boolean;
    hasPassword: boolean;
    unlockedVaultIds: string[];
    emails: Array<{ type: 'primary' | 'recovery'; email: string; verified: boolean }> | null;
  }> {
    const [records, authInfo, unlockedVaultIds] = await Promise.all([
      this.repo.listVaults(userId),
      this.repo.getUserAuthInfo(userId),
      currentJti ? this.repo.getUnlockedVaultIds(userId, currentJti) : Promise.resolve([]),
    ]);
    const primary = records.find((record) => record.purgedAt === null) ?? null;
    const primaryId = primary?.vaultId ?? null;
    const hasPassword = Boolean(authInfo?.passwordHash && authInfo.passwordHash.length > 0);
    const emails = authInfo
      ? [
          ...(authInfo.email?.trim()
            ? [{ type: 'primary' as const, email: authInfo.email.trim(), verified: true }]
            : []),
          ...(authInfo.recoveryEmail?.trim()
            ? [{
                type: 'recovery' as const,
                email: authInfo.recoveryEmail.trim(),
                verified: authInfo.recoveryEmailVerified,
              }]
            : []),
        ]
      : [];
    return {
      primary_vault_id: primaryId,
      vaults: records.map((record) => toVaultDto(record, primaryId)),
      keyVaults: records.map(toKeyVaultOverviewItem),
      serverRecoveryEnabled: primary?.serverRecoveryEnabled ?? false,
      hasPassword,
      unlockedVaultIds,
      emails: emails.length > 0 ? emails : null,
    };
  }

  async unlockVaultForSession(
    userId: string,
    currentJti: string,
    vaultId: string,
  ): Promise<{ unlockedVaultIds: string[] }> {
    const target = await this.repo.getVaultById(userId, vaultId);
    if (!target) {
      throw new AppError('VAULT_NOT_FOUND', 'Key vault not found', 404);
    }
    if (target.purgedAt === null) {
      return { unlockedVaultIds: await this.repo.getUnlockedVaultIds(userId, currentJti) };
    }
    const unlockedVaultIds = await this.repo.appendUnlockedVaultId(userId, currentJti, vaultId);
    return { unlockedVaultIds };
  }

  async initializeVault(userId: string, input: InitializeVaultInput): Promise<VaultDto> {
    const kdfParamsJson = normalizeKdfParamsJson(input.kdfParams, input.kdfParamsJson);
    const nowSec = this.clock.nowSeconds();
    const vaultId = `v_${generateId()}`;
    const vault = {
      vaultId,
      userId,
      purgedAt: null,
      version: 1,
      encryptedMk: input.encryptedMk,
      salt: input.salt,
      kdfAlgo: input.kdfAlgo,
      kdfParamsJson,
      cipherAlgo: input.cipherAlgo,
      serverRecoveryEnabled: false,
      recoveryBlob: null,
      recoverySalt: null,
      recoveryKdfAlgo: null,
      recoveryKdfParamsJson: null,
      recoveryCipherAlgo: null,
      perUserPepperEnc: null,
      serverKekVersion: null,
      recoveryUpdatedAt: null,
      recoveryFailedAttempts: 0,
      recoveryLockedUntil: null,
      recoveryNeedsRewrap: false,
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

    const inserted = await this.repo.initializeVaultAtomic({
      vault,
      identityKey: input.identityPublicKey && input.privateKeyEnvelope
        ? {
            userId,
            vaultId,
            publicKey: input.identityPublicKey,
            privateKeyEnvelope: input.privateKeyEnvelope,
          }
        : undefined,
      wrappedKeys,
    });
    if (!inserted) {
      throw new AppError('VAULT_EXISTS', 'Key vault already exists', 409, {
        legacyBody: { code: 'VAULT_EXISTS', error: 'Key vault already exists' },
      });
    }
    return toVaultDto(vault);
  }

  async deleteOlderVault(userId: string, vaultId: string) {
    const target = await this.repo.getVaultById(userId, vaultId);
    if (!target) {
      throw new AppError('VAULT_NOT_FOUND', 'Key Vault not found', 404);
    }
    if (target.purgedAt === null) {
      throw new AppError(
        'CANNOT_DELETE_PRIMARY_VAULT',
        'You cannot delete your active Key Vault.',
        400,
      );
    }

    const deleted = await this.repo.deleteOlderVault(userId, vaultId);
    if (!deleted) {
      throw new AppError('VAULT_NOT_FOUND', 'Key Vault not found', 404);
    }
    const primary = await this.repo.getVault(userId);
    return {
      deleted: true,
      vaultId,
      primary_vault_id: primary?.vaultId ?? null,
    };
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

  async sendVaultOtp(
    userId: string,
    purpose: VaultOtpPurpose,
    emailTarget?: 'primary' | 'recovery',
  ) {
    const existingVault = await this.repo.getVault(userId);
    if (!existingVault) {
      throw new AppError('VAULT_NOT_FOUND', 'Initialize key vault first', 404);
    }

    const authInfo = await this.repo.getUserAuthInfo(userId);
    if (!authInfo) {
      throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);
    }
    const primaryEmail = authInfo.email?.trim() || null;
    const recoveryEmail =
      authInfo.recoveryEmailVerified && authInfo.recoveryEmail?.trim()
        ? authInfo.recoveryEmail.trim()
        : null;
    const destination =
      emailTarget === 'recovery'
        ? recoveryEmail ?? primaryEmail
        : primaryEmail ?? recoveryEmail;
    if (!destination) {
      throw new AppError(
        'EMAIL_VERIFY_REQUIRED',
        'Verify an email address before requesting a Key Vault code',
        403,
      );
    }

    const nowSec = this.clock.nowSeconds();
    const existing = await this.repo.getOtpChallenge(userId, purpose);
    if (existing && nowSec - existing.lastSentAt < OTP_COOLDOWN_SECONDS) {
      const retryAfter = OTP_COOLDOWN_SECONDS - (nowSec - existing.lastSentAt);
      throw new AppError('OTP_COOLDOWN', 'Wait before requesting another code', 429, {
        legacyBody: {
          code: 'OTP_COOLDOWN',
          error: 'Wait before requesting another code',
          retryAfterSeconds: retryAfter,
        },
      });
    }

    const code = generateNumericCode(6);
    const codeHash = await sha256Hex(`${userId}:${purpose}:${code}`);
    const expiresAt = nowSec + OTP_TTL_SECONDS;
    await this.repo.upsertOtpChallenge({
      userId,
      purpose,
      codeHash,
      attempts: 0,
      lastSentAt: nowSec,
      expiresAt,
    });

    const mailResult = await this.mail.send({
      to: destination,
      subject: `Your Flexiyo Key Vault code: ${code}`,
      text: `Use code ${code} to ${purposeLabel(purpose)}. It expires in 10 minutes.`,
      html: `<p>Use code <strong>${code}</strong> to ${purposeLabel(purpose)}.</p><p>This code expires in 10 minutes.</p>`,
    });
    if (!mailResult.ok) {
      throw new AppError('MAIL_FAILED', mailResult.error || 'Failed to send code', 502);
    }

    return {
      sent: true,
      expiresAt,
      cooldownSeconds: OTP_COOLDOWN_SECONDS,
    };
  }

  async verifyVaultOtp(userId: string, purpose: VaultOtpPurpose, code: string) {
    const nowSec = this.clock.nowSeconds();
    const challenge = await this.repo.getOtpChallenge(userId, purpose);
    if (!challenge || challenge.expiresAt < nowSec || challenge.attempts >= OTP_MAX_ATTEMPTS) {
      throw new AppError('INVALID_OTP', 'Code is invalid or expired', 400);
    }

    const candidateHash = await sha256Hex(`${userId}:${purpose}:${code.trim()}`);
    if (!timingSafeEqualString(candidateHash, challenge.codeHash)) {
      await this.repo.incrementOtpAttempts(userId, purpose);
      throw new AppError('INVALID_OTP', 'Code is invalid or expired', 400);
    }

    await this.repo.deleteOtpChallenge(userId, purpose);
    const vaultOtpToken = generateRandomToken(32);
    const tokenHash = await sha256Hex(vaultOtpToken);
    const expiresAt = nowSec + OTP_TOKEN_TTL_SECONDS;
    await this.repo.storeOtpToken({
      tokenHash,
      userId,
      purpose,
      expiresAt,
      createdAt: nowSec,
    });

    return { vaultOtpToken, expiresAt, purpose };
  }

  async listOtherDevices(userId: string, currentJti: string): Promise<{ devices: OtherDeviceDto[] }> {
    const devices = await this.repo.listOtherActiveDevices(userId, currentJti);
    return { devices };
  }

  private async verifyOtpOrPassword(params: {
    userId: string;
    purpose: VaultOtpPurpose;
    vaultOtpToken?: string;
    password?: string;
    allowFreshInit?: boolean;
    isFreshInit?: boolean;
  }): Promise<void> {
    const nowSec = this.clock.nowSeconds();
    if (params.vaultOtpToken) {
      const tokenHash = await sha256Hex(params.vaultOtpToken);
      const ok = await this.repo.consumeOtpToken({
        tokenHash,
        userId: params.userId,
        purpose: params.purpose,
        allowUnifiedKeyVault: true,
        nowSec,
      });
      if (!ok) {
        throw new AppError('INVALID_OTP_TOKEN', 'Verification token is invalid or expired', 403);
      }
      return;
    }

    if (params.password) {
      const authInfo = await this.repo.getUserAuthInfo(params.userId);
      if (!authInfo || !(await verifyPassword(params.password, authInfo.passwordHash))) {
        throw new AppError('INVALID_CREDENTIALS', 'Incorrect password', 401);
      }
      return;
    }

    if (params.allowFreshInit && params.isFreshInit) {
      const vault = await this.repo.getVault(params.userId);
      if (vault && !vault.serverRecoveryEnabled && vault.recoveryBlob === null) {
        return;
      }
    }

    throw new AppError('VERIFICATION_REQUIRED', 'Email OTP or password verification required', 403);
  }

  async prepareRecovery(userId: string, input: PrepareRecoveryInput) {
    if (!this.pepperCipher.isConfigured()) {
      throw new AppError(
        'SERVER_KEK_NOT_CONFIGURED',
        'Server Assisted Recovery is not configured on this server',
        503,
      );
    }

    const existingVault = await this.repo.getVault(userId);
    if (!existingVault) {
      throw new AppError('VAULT_NOT_FOUND', 'Initialize key vault first', 404);
    }

    const authInfo = await this.repo.getUserAuthInfo(userId);
    if (!authInfo || !authInfo.passwordHash) {
      throw new AppError(
        'PASSWORD_NOT_SET',
        'Set a login password before enabling Server Assisted Recovery',
        400,
      );
    }

    await this.verifyOtpOrPassword({
      userId,
      purpose: 'toggle_recovery',
      vaultOtpToken: input.vaultOtpToken,
      password: input.password,
      allowFreshInit: true,
      isFreshInit: input.isFreshInit,
    });

    const pepperBytes = crypto.getRandomValues(new Uint8Array(32));
    const { perUserPepperEnc, serverKekVersion } = await this.pepperCipher.encryptPepper(
      userId,
      pepperBytes,
    );
    const pepperTicket = generateRandomToken(32);
    const ticketHash = await sha256Hex(pepperTicket);
    const nowSec = this.clock.nowSeconds();
    await this.repo.storePepperTicket({
      ticketHash,
      userId,
      perUserPepperEnc,
      serverKekVersion,
      expiresAt: nowSec + PEPPER_TICKET_TTL_SECONDS,
      createdAt: nowSec,
    });

    return {
      perUserPepper: base64urlEncode(pepperBytes),
      serverKekVersion,
      pepperTicket,
    };
  }

  async commitRecovery(userId: string, input: CommitRecoveryInput): Promise<VaultDto> {
    const existing = await this.repo.getVault(userId);
    if (!existing) {
      throw new AppError('VAULT_NOT_FOUND', 'Key vault not found', 404);
    }

    const existingVault = await this.repo.getVault(userId);
    if (!existingVault) {
      throw new AppError('VAULT_NOT_FOUND', 'Initialize key vault first', 404);
    }

    const authInfo = await this.repo.getUserAuthInfo(userId);
    if (!authInfo || !authInfo.passwordHash) {
      throw new AppError(
        'PASSWORD_NOT_SET',
        'Set a login password before enabling Server Assisted Recovery',
        400,
      );
    }

    await this.verifyOtpOrPassword({
      userId,
      purpose: 'toggle_recovery',
      vaultOtpToken: input.vaultOtpToken,
      password: input.password,
      allowFreshInit: true,
      isFreshInit: input.isFreshInit,
    });

    const nowSec = this.clock.nowSeconds();
    const ticketHash = await sha256Hex(input.pepperTicket);
    const ticket = await this.repo.consumePepperTicket({ ticketHash, userId, nowSec });
    if (!ticket) {
      throw new AppError('INVALID_PEPPER_TICKET', 'Recovery preparation ticket expired or invalid', 400);
    }

    const recoveryKdfParamsJson = normalizeKdfParamsJson(
      input.recoveryKdfParams,
      input.recoveryKdfParamsJson,
    );
    const updated = await this.repo.commitRecoveryWrapper({
      userId,
      recoveryBlob: input.recoveryBlob,
      recoverySalt: input.recoverySalt,
      recoveryKdfAlgo: input.recoveryKdfAlgo,
      recoveryKdfParamsJson,
      recoveryCipherAlgo: input.recoveryCipherAlgo,
      perUserPepperEnc: ticket.perUserPepperEnc,
      serverKekVersion: ticket.serverKekVersion,
      updatedAt: nowSec,
    });
    if (!updated) {
      throw new AppError('VAULT_NOT_FOUND', 'Key vault not found', 404);
    }

    await this.realtime
      .notifyInboxes([userId], () => [
        { type: 'vault_recovery_updated', serverRecoveryEnabled: true },
      ])
      .catch(() => {});

    return toVaultDto(updated);
  }

  async unlockRecovery(userId: string, ipHash: string, input: UnlockRecoveryInput) {
    const nowSec = this.clock.nowSeconds();
    const ipRate = await this.repo.checkAndIncrementRateLimit({
      rateKey: `recover:ip:${ipHash}`,
      limit: 20,
      windowSeconds: 15 * 60,
      lockSeconds: 15 * 60,
      nowSec,
    });
    if (!ipRate.allowed) {
      throw new AppError('RATE_LIMITED', 'Too many recovery attempts. Try again later.', 429);
    }

    const vault = await this.repo.getVault(userId);
    if (!vault || !vault.serverRecoveryEnabled || !vault.recoveryBlob || !vault.perUserPepperEnc) {
      throw new AppError(
        'RECOVERY_NOT_ENABLED',
        'Server Assisted Recovery is not enabled for this account',
        404,
      );
    }
    if (vault.recoveryLockedUntil && vault.recoveryLockedUntil > nowSec) {
      throw new AppError('RECOVERY_LOCKED', 'Too many failed recovery attempts. Try again later.', 429, {
        legacyBody: {
          code: 'RECOVERY_LOCKED',
          error: 'Too many failed recovery attempts. Try again later.',
          lockedUntil: vault.recoveryLockedUntil,
        },
      });
    }

    const tokenHash = await sha256Hex(input.vaultOtpToken);
    const otpValid = await this.repo.consumeOtpToken({
      tokenHash,
      userId,
      purpose: 'recover',
      allowUnifiedKeyVault: true,
      nowSec,
    });
    if (!otpValid) {
      throw new AppError('INVALID_OTP_TOKEN', 'Verification code expired or already used', 403);
    }

    const existingVault = await this.repo.getVault(userId);
    if (!existingVault) {
      throw new AppError('VAULT_NOT_FOUND', 'Initialize key vault first', 404);
    }

    const authInfo = await this.repo.getUserAuthInfo(userId);
    if (!authInfo || !authInfo.passwordHash) {
      throw new AppError(
        'RECOVERY_NOT_ENABLED',
        'Server Assisted Recovery requires a login password',
        404,
      );
    }
    const passwordOk = await verifyPassword(input.password, authInfo.passwordHash);
    if (!passwordOk) {
      const failure = await this.repo.recordRecoveryFailure({
        userId,
        maxAttempts: RECOVERY_MAX_FAILED_ATTEMPTS,
        lockSeconds: RECOVERY_LOCK_SECONDS,
        nowSec,
      });
      throw new AppError('INVALID_CREDENTIALS', 'Incorrect password', 401, {
        legacyBody: {
          code: 'INVALID_CREDENTIALS',
          error: 'Incorrect password',
          attemptsRemaining: Math.max(0, RECOVERY_MAX_FAILED_ATTEMPTS - failure.attempts),
          lockedUntil: failure.lockedUntil,
        },
      });
    }

    if (!this.pepperCipher.isConfigured()) {
      throw new AppError(
        'SERVER_KEK_NOT_CONFIGURED',
        'Server Assisted Recovery is not configured on this server',
        503,
      );
    }

    const kekVersion = vault.serverKekVersion ?? this.pepperCipher.getCurrentVersion();
    const pepperBytes = await this.pepperCipher.decryptPepper(
      userId,
      vault.perUserPepperEnc,
      kekVersion,
    );
    await this.repo.resetRecoveryFailures(userId);
    const recoveryTicket = generateRandomToken(32);
    const recoveryTicketHash = await sha256Hex(recoveryTicket);
    await this.repo.storePepperTicket({
      ticketHash: recoveryTicketHash,
      userId,
      perUserPepperEnc: vault.perUserPepperEnc,
      serverKekVersion: kekVersion,
      expiresAt: nowSec + PEPPER_TICKET_TTL_SECONDS,
      createdAt: nowSec,
    });

    return {
      vaultId: vault.vaultId,
      primary_vault_id: vault.vaultId,
      recoveryTicket,
      recoveryBlob: vault.recoveryBlob,
      recoverySalt: vault.recoverySalt,
      recoveryKdfAlgo: vault.recoveryKdfAlgo,
      recoveryKdfParams: vault.recoveryKdfParamsJson
        ? parseKdfParams(vault.recoveryKdfParamsJson)
        : {},
      recoveryCipherAlgo: vault.recoveryCipherAlgo,
      perUserPepper: base64urlEncode(pepperBytes),
      vaultVersion: vault.version,
    };
  }

  async recoverPassphrase(
    userId: string,
    input: RecoverPassphraseInput,
  ): Promise<VaultDto> {
    const nowSec = this.clock.nowSeconds();
    const ticketHash = await sha256Hex(input.recoveryTicket);
    const ticket = await this.repo.consumePepperTicket({
      ticketHash,
      userId,
      nowSec,
    });
    const activeVault = await this.repo.getVault(userId);
    if (!ticket || !activeVault || ticket.perUserPepperEnc !== activeVault.perUserPepperEnc) {
      throw new AppError('INVALID_RECOVERY_TICKET', 'Recovery authorization expired or invalid', 403);
    }
    const updated = await this.repo.updatePassphraseOptimistic({
      userId,
      vaultId: activeVault.vaultId,
      expectedVersion: input.expectedVersion,
      encryptedMk: input.encryptedMk,
      salt: input.salt,
      kdfAlgo: input.kdfAlgo,
      kdfParamsJson: normalizeKdfParamsJson(input.kdfParams, input.kdfParamsJson),
      cipherAlgo: input.cipherAlgo,
      updatedAt: nowSec,
    });
    if (!updated) {
      throw new AppError('VAULT_VERSION_CONFLICT', 'Vault version conflict', 409, {
        legacyBody: {
          code: 'VAULT_VERSION_CONFLICT',
          error: 'Vault version conflict',
          currentVersion: activeVault.version,
        },
      });
    }
    return toVaultDto(updated, updated.vaultId);
  }

  async disableRecovery(userId: string, input: DisableRecoveryInput): Promise<VaultDto> {
    const nowSec = this.clock.nowSeconds();
    const tokenHash = await sha256Hex(input.vaultOtpToken);
    const otpValid = await this.repo.consumeOtpToken({
      tokenHash,
      userId,
      purpose: 'toggle_recovery',
      allowUnifiedKeyVault: true,
      nowSec,
    });
    if (!otpValid) {
      throw new AppError('INVALID_OTP_TOKEN', 'Verification code expired or already used', 403);
    }

    const updated = await this.repo.disableServerRecovery(userId, nowSec);
    if (!updated) {
      throw new AppError('VAULT_NOT_FOUND', 'Key vault not found', 404);
    }

    await this.realtime
      .notifyInboxes([userId], () => [
        { type: 'vault_recovery_updated', serverRecoveryEnabled: false },
      ])
      .catch(() => {});

    return toVaultDto(updated);
  }

  async changePassphrase(userId: string, input: ChangePassphraseInput): Promise<VaultDto> {
    const primary = await this.repo.getVault(userId);
    if (!primary) {
      throw new AppError('VAULT_NOT_FOUND', 'Key vault not found', 404, {
        legacyBody: { code: 'VAULT_NOT_FOUND', error: 'Key vault not found' },
      });
    }
    if (input.vaultId && input.vaultId !== primary.vaultId) {
      throw new AppError(
        'CANNOT_CHANGE_SECONDARY_VAULT',
        'Passphrase can only be changed on the primary key vault.',
        400,
      );
    }
    const existing = primary;
    const nowSec = this.clock.nowSeconds();
    if (input.vaultOtpToken) {
      const tokenHash = await sha256Hex(input.vaultOtpToken);
      const otpValid = await this.repo.consumeOtpToken({
        tokenHash,
        userId,
        purpose: 'change',
        allowUnifiedKeyVault: true,
        nowSec,
      });
      if (!otpValid) {
        throw new AppError('INVALID_OTP_TOKEN', 'Verification code expired or already used', 403);
      }
    } else {
      const authInfo = await this.repo.getUserAuthInfo(userId);
      if (authInfo?.email?.trim() || authInfo?.recoveryEmail?.trim()) {
        throw new AppError('VERIFICATION_REQUIRED', 'Email verification is required', 403);
      }
    }

    const kdfParamsJson = normalizeKdfParamsJson(input.kdfParams, input.kdfParamsJson);
    const updated = await this.repo.updatePassphraseOptimistic({
      userId,
      vaultId: existing.vaultId,
      expectedVersion: input.expectedVersion,
      encryptedMk: input.encryptedMk,
      salt: input.salt,
      kdfAlgo: input.kdfAlgo,
      kdfParamsJson,
      cipherAlgo: input.cipherAlgo,
      updatedAt: nowSec,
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

    await this.realtime
      .notifyInboxes([userId], () => [
        {
          type: 'vault_version_updated',
          primary_vault_id: updated.vaultId,
          vaultVersion: updated.version,
          reason: 'passphrase_changed',
        },
      ])
      .catch(() => {});

    return toVaultDto(updated, updated.vaultId);
  }

  async resetVault(
    userId: string,
    _currentJti: string,
    input: ResetVaultInput,
  ): Promise<VaultDto & { deletedOldestVaultId: string | null }> {
    const nowSec = this.clock.nowSeconds();
    const authInfo = await this.repo.getUserAuthInfo(userId);
    const emailConfigured = Boolean(
      authInfo?.email?.trim() || authInfo?.recoveryEmail?.trim(),
    );
    if (input.vaultOtpToken) {
      const tokenHash = await sha256Hex(input.vaultOtpToken);
      const otpValid = await this.repo.consumeOtpToken({
        tokenHash,
        userId,
        purpose: 'reset',
        allowUnifiedKeyVault: true,
        nowSec,
      });
      if (!otpValid) {
        throw new AppError('INVALID_OTP_TOKEN', 'Verification code expired or already used', 403);
      }
    } else if (emailConfigured) {
      throw new AppError('VERIFICATION_REQUIRED', 'Email verification is required', 403);
    }

    const kdfParamsJson = normalizeKdfParamsJson(input.kdfParams, input.kdfParamsJson);
    const newVault = {
      vaultId: `v_${generateId()}`,
      userId,
      purgedAt: null,
      version: 1,
      encryptedMk: input.encryptedMk,
      salt: input.salt,
      kdfAlgo: input.kdfAlgo,
      kdfParamsJson,
      cipherAlgo: input.cipherAlgo,
      serverRecoveryEnabled: false,
      recoveryBlob: null,
      recoverySalt: null,
      recoveryKdfAlgo: null,
      recoveryKdfParamsJson: null,
      recoveryCipherAlgo: null,
      perUserPepperEnc: null,
      serverKekVersion: null,
      recoveryUpdatedAt: null,
      recoveryFailedAttempts: 0,
      recoveryLockedUntil: null,
      recoveryNeedsRewrap: false,
      createdAt: nowSec,
      updatedAt: nowSec,
    };

    const result = await this.repo.resetVaultAtomic({
      vault: newVault,
      nowSec,
      identityKey: {
        userId,
        vaultId: newVault.vaultId,
        publicKey: input.identityPublicKey,
        privateKeyEnvelope: input.privateKeyEnvelope,
      },
    });

    await this.realtime
      .notifyInboxes([userId], () => [
        {
          type: 'vault_version_updated',
          vaultVersion: result.vault.version,
          primary_vault_id: result.vault.vaultId,
          reason: 'vault_reset',
        },
      ])
      .catch(() => {});

    return {
      ...toVaultDto(result.vault, result.vault.vaultId),
      deletedOldestVaultId: result.deletedOldestVaultId,
    };
  }

  async markRecoveryNeedsRewrap(userId: string): Promise<void> {
    await this.repo.markRecoveryNeedsRewrap(userId, this.clock.nowSeconds());
  }
}
