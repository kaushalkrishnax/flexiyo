import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import {
  generateNumericCode,
  hashPassword,
  sha256Hex,
  timingSafeEqualString,
} from '../../ports/crypto.port.js';
import type { MailPort } from '../../ports/mail.port.js';
import type { AccountsRepository } from './accounts.repository.interface.js';

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const DOB_RE = /^\d{4}-\d{2}-\d{2}$/;
const PASSWORD_OTP_TTL_SECONDS = 300;
const DATA_RESET_GRACE_SECONDS = 15 * 86_400;
const DELETION_GRACE_SECONDS = 30 * 86_400;

export interface AccountVerificationCoordinator {
  issueEmailVerificationCode(
    userId: string,
    email: string,
  ): Promise<{ sent: boolean; capped?: boolean; code?: string; error?: string; reason?: string }>;
  verifyEmailCodeWithEmail(
    userId: string,
    code: string,
  ): Promise<{ ok: boolean; email?: string }>;
}

export class AccountsService {
  constructor(
    private readonly accountsRepo: AccountsRepository,
    private readonly verification: AccountVerificationCoordinator,
    private readonly mail: MailPort,
    private readonly clock: Clock,
    private readonly onPasswordChanged?: (userId: string) => Promise<void>,
  ) {}

  async getAccountOverview(params: {
    userId: string;
    jti?: string;
    installationId: string;
  }) {
    const account = await this.accountsRepo.findAccount(params.userId);
    if (!account) {
      throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);
    }

    const sessions = await this.accountsRepo.listActiveSessions(params.userId);
    const currentSession =
      sessions.find(
        (s) =>
          (params.installationId && s.installation_id === params.installationId) ||
          (params.jti && s.jti === params.jti),
      ) ?? null;

    if (currentSession) {
      await this.accountsRepo.touchSessionLastSeen(currentSession.id);
    }

    const currentSessionId = currentSession?.id ?? -1;
    const profiles = await this.accountsRepo.listProfilesWithMountState(
      params.userId,
      currentSessionId,
    );
    const hasPrimaryEmail = Boolean(account.email && account.email.trim().length > 0);
    const nowSec = this.clock.nowSeconds();

    return {
      account: {
        id: account.id,
        account_name: account.account_name ?? null,
        email: account.email ?? null,
        recovery_email: account.recovery_email ?? null,
        recovery_email_verified: account.recovery_email_verified === 1,
        dob: account.dob ?? null,
        data_reset_scheduled_at: account.data_reset_scheduled_at ?? null,
        deletion_scheduled_at: account.deletion_scheduled_at ?? null,
        created_at: account.created_at,
        profile_quota: hasPrimaryEmail ? 3 : 1,
      },
      profiles: profiles.map((p) => ({
        id: p.id,
        username: p.username,
        name: p.name ?? null,
        avatar_url: p.avatar_url ?? null,
        banner_url: p.banner_url ?? null,
        profile_number: p.profile_number,
        profile_type: p.profile_type,
        is_private: p.is_private === 1,
        deactivated_at: p.deactivated_at ?? null,
        deletion_scheduled_at: p.deletion_scheduled_at ?? null,
        is_mounted: p.is_mounted === 1,
        created_at: p.created_at,
      })),
      sessions: sessions.map((s) => ({
        id: s.id,
        installation_id: s.installation_id,
        status: s.status,
        created_at: s.created_at,
        last_seen_at: currentSession?.id === s.id ? nowSec : s.last_seen_at,
        is_current: currentSession?.id === s.id,
      })),
    };
  }

  async updateDetails(
    userId: string,
    body: { account_name?: string | null; dob?: string | null; email?: string | null },
  ) {
    const existing = await this.accountsRepo.findDetails(userId);
    if (!existing) {
      throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);
    }

    let nextAccountName = existing.accountName;
    if (body.account_name !== undefined) {
      const trimmed = (body.account_name ?? '').trim();
      if (trimmed.length > 80) {
        throw new AppError('INVALID_ACCOUNT_NAME', 'Account name must be 80 characters or fewer', 400);
      }
      nextAccountName = trimmed.length > 0 ? trimmed : null;
    }

    let nextDob = existing.dob;
    if (body.dob !== undefined) {
      const trimmed = (body.dob ?? '').trim();
      if (trimmed.length > 0 && !DOB_RE.test(trimmed)) {
        throw new AppError('INVALID_DOB', 'Date of birth must use YYYY MM DD format', 400);
      }
      nextDob = trimmed.length > 0 ? trimmed : null;
    }

    if (body.email !== undefined) {
      const normalized = (body.email ?? '').trim().toLowerCase();
      if (normalized !== (existing.email ?? '').toLowerCase()) {
        throw new AppError(
          'EMAIL_VERIFY_REQUIRED',
          'Verify your email address in Manage Emails before saving',
          400,
        );
      }
    }

    await this.accountsRepo.updateDetails(userId, nextAccountName, nextDob);
    return {
      account_name: nextAccountName,
      dob: nextDob,
      email: existing.email,
    };
  }

  async updateRecoveryEmail(userId: string, rawEmail: string | null | undefined) {
    const normalized = (rawEmail ?? '').trim().toLowerCase();
    if (normalized.length > 0 && !EMAIL_RE.test(normalized)) {
      throw new AppError('INVALID_EMAIL', 'Valid recovery email address is required', 400);
    }
    const nextValue = normalized.length > 0 ? normalized : null;
    await this.accountsRepo.updateRecoveryEmail(userId, nextValue);
    return {
      recovery_email: nextValue,
      recovery_email_verified: false,
    };
  }

  async requestVerifyEmail(
    userId: string,
    targetInput: string | undefined,
    emailInput: string | undefined,
  ) {
    const target = targetInput === 'recovery' ? 'recovery' : 'primary';
    const user = await this.accountsRepo.findEmails(userId);
    if (!user) {
      throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);
    }

    const requestedEmail = (emailInput ?? '').trim().toLowerCase();
    const targetEmail =
      requestedEmail || (target === 'recovery' ? (user.recoveryEmail ?? '') : (user.email ?? ''));
    if (!targetEmail || !EMAIL_RE.test(targetEmail)) {
      throw new AppError('NO_TARGET_EMAIL', 'No valid target email address configured', 400);
    }

    if (
      target === 'primary' &&
      requestedEmail &&
      requestedEmail !== (user.email ?? '').toLowerCase()
    ) {
      const conflict = await this.accountsRepo.emailUsedByOther(requestedEmail, userId);
      if (conflict) {
        throw new AppError('EMAIL_TAKEN', 'Email already registered with another account', 409);
      }
    }

    const { sent, capped, error, reason } = await this.verification.issueEmailVerificationCode(
      userId,
      targetEmail,
    );
    if (capped) {
      throw new AppError(
        'EMAIL_DAILY_LIMIT',
        'Too many verification emails today. Try again tomorrow.',
        429,
      );
    }
    if (!sent) {
      throw new AppError('EMAIL_DELIVERY_FAILED', error || 'Email delivery failed', 502, {
        legacyBody: {
          error: error || 'Email delivery failed',
          reason: reason || 'delivery_failed',
        },
      });
    }

    return { message: 'Verification code sent', email: targetEmail, target, codeSent: true };
  }

  async confirmVerifyEmail(
    userId: string,
    targetInput: string | undefined,
    rawCode: string | undefined,
  ) {
    const target = targetInput === 'recovery' ? 'recovery' : 'primary';
    const code = (rawCode ?? '').trim();
    if (!/^\d{6}$/.test(code)) {
      throw new AppError('INVALID_CODE_FORMAT', 'Enter the 6 digit code from your email', 400);
    }

    const check = await this.verification.verifyEmailCodeWithEmail(userId, code);
    if (!check.ok || !check.email) {
      throw new AppError('INVALID_CODE', 'That code is invalid or expired', 400);
    }

    if (target === 'recovery') {
      await this.accountsRepo.setVerifiedRecoveryEmail(userId, check.email);
    } else {
      const conflict = await this.accountsRepo.emailUsedByOther(check.email.toLowerCase(), userId);
      if (conflict) {
        throw new AppError('EMAIL_TAKEN', 'Email already registered with another account', 409);
      }
      await this.accountsRepo.setVerifiedPrimaryEmail(userId, check.email.toLowerCase());
    }

    return { verified: true, target, email: check.email };
  }

  async requestPasswordOtp(userId: string, targetInput?: string) {
    const user = await this.accountsRepo.findEmails(userId);
    if (!user) {
      throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);
    }

    let destination: string | null = null;
    if (targetInput === 'recovery' && user.recoveryEmailVerified === 1 && user.recoveryEmail) {
      destination = user.recoveryEmail;
    } else if (user.email && user.email.trim().length > 0) {
      destination = user.email;
    } else if (user.recoveryEmailVerified === 1 && user.recoveryEmail) {
      destination = user.recoveryEmail;
    }

    if (!destination) {
      throw new AppError(
        'EMAIL_VERIFY_REQUIRED',
        'Verify your primary or recovery email before resetting password',
        403,
      );
    }

    const otp = generateNumericCode(6);
    const tokenHash = await sha256Hex(`${userId}:${otp}`);
    const expiresAt = this.clock.nowSeconds() + PASSWORD_OTP_TTL_SECONDS;
    await this.accountsRepo.savePasswordOtp(userId, tokenHash, expiresAt);

    const mail = await this.mail.send({
      to: destination,
      subject: 'Your Flexiyo password change code',
      html: `<p>Your password change code is <strong>${otp}</strong>.</p><p>This code expires in 5 minutes.</p>`,
      text: `Your Flexiyo password change code is ${otp}. This code expires in 5 minutes.`,
    });
    if (!mail.ok) {
      throw new AppError('MAIL_FAILED', mail.error || 'Failed to send password OTP', 502);
    }

    return {
      sent: true,
      email: destination,
      expires_at: expiresAt,
      ttl_seconds: PASSWORD_OTP_TTL_SECONDS,
    };
  }

  async changePassword(params: {
    userId: string;
    currentJti?: string;
    otp: string;
    newPassword: string;
  }) {
    const otp = params.otp.trim();
    if (!/^\d{6}$/.test(otp)) {
      throw new AppError('INVALID_OTP_FORMAT', 'Enter the 6 digit OTP code', 400);
    }
    if (params.newPassword.length < 8) {
      throw new AppError('PASSWORD_TOO_SHORT', 'New password must be at least 8 characters', 400);
    }

    const stored = await this.accountsRepo.findPasswordOtp(params.userId);
    if (!stored) {
      throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);
    }

    const now = this.clock.nowSeconds();
    if (!stored.tokenHash || !stored.expiresAt || stored.expiresAt < now) {
      throw new AppError('INVALID_OTP', 'Password OTP is invalid or expired', 400);
    }

    const candidateHash = await sha256Hex(`${params.userId}:${otp}`);
    if (!timingSafeEqualString(candidateHash, stored.tokenHash)) {
      throw new AppError('INVALID_OTP', 'Password OTP is invalid or expired', 400);
    }

    const newPasswordHash = await hashPassword(params.newPassword);
    const revokedCount = await this.accountsRepo.changePasswordAndRevokeOthers({
      userId: params.userId,
      newPasswordHash,
      currentJti: params.currentJti ?? '',
      nowSec: now,
    });
    if (this.onPasswordChanged) {
      await this.onPasswordChanged(params.userId).catch(() => {});
    }

    return { changed: true, revoked_sessions_count: revokedCount, recovery_needs_rewrap: true };
  }

  async exportAccount(userId: string) {
    const exported = await this.accountsRepo.exportAccountData(userId);
    if (!exported.account) {
      throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);
    }
    return {
      exported_at: this.clock.nowSeconds(),
      account: exported.account,
      profiles: exported.profiles,
      social_graph: {
        followers: exported.followers,
        following: exported.following,
      },
      sessions: exported.sessions,
    };
  }

  async scheduleReset(userId: string) {
    const scheduledAt = this.clock.nowSeconds() + DATA_RESET_GRACE_SECONDS;
    await this.accountsRepo.setDataResetScheduledAt(userId, scheduledAt);
    return { data_reset_scheduled_at: scheduledAt };
  }

  async cancelReset(userId: string) {
    await this.accountsRepo.setDataResetScheduledAt(userId, null);
    return { data_reset_scheduled_at: null };
  }

  async scheduleDeletion(userId: string) {
    const scheduledAt = this.clock.nowSeconds() + DELETION_GRACE_SECONDS;
    await this.accountsRepo.setDeletionScheduledAt(userId, scheduledAt);
    return { deletion_scheduled_at: scheduledAt };
  }

  async cancelDeletion(userId: string) {
    await this.accountsRepo.setDeletionScheduledAt(userId, null);
    return { deletion_scheduled_at: null };
  }

  async revokeSession(userId: string, rawSessionId: string) {
    const idNum = Number(rawSessionId);
    if (!Number.isInteger(idNum) || idNum <= 0) {
      throw new AppError('INVALID_SESSION_ID', 'Invalid session id', 400);
    }
    const session = await this.accountsRepo.findSessionForRevoke(userId, idNum);
    if (!session) {
      throw new AppError('SESSION_NOT_FOUND', 'Session not found', 404);
    }
    await this.accountsRepo.revokeSession(userId, idNum, session.jti, this.clock.nowSeconds());
    return { revoked: true, session_id: idNum };
  }
}
