import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import type { AppConfig } from '../../core/config.js';
import {
  generateId,
  generateNumericCode,
  hashPassword,
  hmacSha256Hex,
  signJWT,
  timingSafeEqualString,
  verifyPassword,
} from '../../ports/crypto.port.js';
import type { MailPort } from '../../ports/mail.port.js';
import type { GoogleAuthInput, LoginInput, RegisterInput } from './auth.dto.js';
import type { AuthRepository } from './auth.repository.interface.js';

export const DAILY_EMAIL_LIMIT = 3;
const CODE_TTL_SECONDS = 10 * 60;
const DAY_WINDOW_SECONDS = 24 * 60 * 60;
const MAX_CODE_ATTEMPTS = 5;
const HASH_CONTEXT = 'flexiyo-email-code:';
const JWT_EXPIRES_SECONDS = 604800;

export interface AuthSessionCoordinator {
  createSession(params: {
    userId: string;
    jti: string;
    installationId: string;
    deviceName?: string;
    platform?: string;
  }): Promise<number>;
  enforceSingleSessionOnLogin(params: {
    userId: string;
    newJti: string;
    installationId: string;
    deviceName?: string;
    platform?: string;
    replaceSessionId?: number;
  }): Promise<number>;
  revokeSessionForUser(userId: string, jti: string): Promise<void>;
}

export class AuthService {
  constructor(
    private readonly authRepo: AuthRepository,
    private readonly sessions: AuthSessionCoordinator,
    private readonly mail: MailPort,
    private readonly config: Pick<AppConfig, 'jwtSecret' | 'googleOauthClientId'>,
    private readonly clock: Clock,
  ) {}

  async register(input: RegisterInput) {
    const exists = await this.authRepo.usernameExists(input.username);
    if (exists) {
      throw new AppError('USERNAME_TAKEN', 'Username already taken', 409);
    }

    const userId = generateId();
    const profileId = generateId();
    const passwordHash = await hashPassword(input.password);
    const now = this.clock.nowSeconds();

    await this.authRepo.createAccountWithPrimaryProfile({
      userId,
      profileId,
      username: input.username,
      passwordHash,
      email: input.email?.trim() || undefined,
      nowSec: now,
    });

    const jti = generateId();
    const token = await signJWT(
      { sub: userId, username: input.username, jti },
      this.config.jwtSecret,
      JWT_EXPIRES_SECONDS,
    );
    const sessionId = await this.sessions.createSession({
      userId,
      jti,
      installationId: input.installationId,
      deviceName: input.deviceName,
      platform: input.platform,
    });

    return {
      token,
      sessionId,
      profile_id: profileId,
      user: { id: userId, username: input.username, emailVerified: false, createdAt: now },
      hasKeyVault: false,
      hasPassword: true,
      emails: input.email?.trim()
        ? [{ type: 'primary' as const, email: input.email.trim(), verified: false }]
        : null,
      vaultVersion: null,
      primary_vault_id: null,
    };
  }

  async login(input: LoginInput) {
    const identifier = input.emailOrUsername.trim();
    const user = await this.authRepo.findByIdentifier(identifier);
    if (!user) {
      // Dummy hash keeps timing consistent when the username does not exist.
      await hashPassword(input.password);
      throw new AppError('INVALID_CREDENTIALS', 'Invalid credentials', 401);
    }

    const valid = await verifyPassword(input.password, user.passwordHash);
    if (!valid) {
      throw new AppError('INVALID_CREDENTIALS', 'Invalid credentials', 401);
    }

    if (user.deactivatedAt != null) {
      await this.authRepo.reactivateProfile(user.profileId, this.clock.nowSeconds());
    }

    const jti = generateId();
    const token = await signJWT(
      { sub: user.id, username: user.username, jti },
      this.config.jwtSecret,
      JWT_EXPIRES_SECONDS,
    );
    const sessionId = await this.sessions.enforceSingleSessionOnLogin({
      userId: user.id,
      newJti: jti,
      installationId: input.installationId,
      deviceName: input.deviceName,
      platform: input.platform,
      replaceSessionId: input.replaceSessionId,
    });
    const vaultSummary = await this.authRepo.findVaultSummary(user.id);

    return {
      token,
      sessionId,
      profile_id: user.profileId,
      user: {
        id: user.id,
        username: user.username,
        email: user.email ?? null,
        emailVerified: Boolean(user.email && user.email.trim().length > 0),
        createdAt: user.createdAt,
      },
      ...vaultSummary,
    };
  }

  async logout(params: { jti?: string; userId: string; exp: number }) {
    if (params.jti) {
      await this.authRepo.revokeToken(params.jti, params.userId, params.exp);
      await this.sessions.revokeSessionForUser(params.userId, params.jti);
    }
    return { message: 'Logged out successfully' };
  }

  async getMe(userId: string, sessionId?: number) {
    const [user, vaultSummary, profiles] = await Promise.all([
      this.authRepo.findMe(userId),
      this.authRepo.findVaultSummary(userId),
      this.authRepo.listProfiles(userId),
    ]);
    if (!user) {
      throw new AppError('USER_NOT_FOUND', 'User not found', 404);
    }
    return {
      id: user.id,
      sessionId,
      profile_id: user.profileId,
      username: user.username ?? 'user',
      email: user.email ?? null,
      emailVerified: Boolean(user.email && user.email.trim().length > 0),
      createdAt: user.createdAt,
      profiles,
      ...vaultSummary,
    };
  }

  async verifyCurrentPassword(userId: string, password: string): Promise<{ verified: boolean }> {
    if (!password || password.length === 0) {
      throw new AppError('INVALID_PASSWORD', 'Password is required', 400);
    }
    const hash = await this.authRepo.findPasswordHash(userId);
    if (!hash) {
      throw new AppError('INVALID_CREDENTIALS', 'Invalid credentials', 401);
    }
    const ok = await verifyPassword(password, hash);
    if (!ok) {
      throw new AppError('INVALID_CREDENTIALS', 'Incorrect password', 401);
    }
    return { verified: true };
  }

  async checkUsername(rawUsername: string) {
    const username = rawUsername.trim();
    if (!username) {
      throw new AppError('USERNAME_REQUIRED', 'Username is required', 400, {
        legacyBody: { available: false, error: 'Username is required' },
      });
    }
    if (username.length < 3) {
      return { available: false, message: 'Username must be at least 3 characters.' };
    }
    if (username.length > 30) {
      return { available: false, message: 'Username must be at most 30 characters.' };
    }
    if (!/^[a-zA-Z0-9_.]+$/.test(username)) {
      return {
        available: false,
        message: 'Username may only contain letters, numbers, underscores, and dots.',
      };
    }
    if (username.startsWith('.') || username.endsWith('.')) {
      return {
        available: false,
        message: 'Username cannot start or end with a dot.',
      };
    }
    const exists = await this.authRepo.usernameExists(username);
    if (exists) {
      return { available: false, message: `The username ${username} is not available.` };
    }
    return { available: true, message: 'Username is available' };
  }

  async handleGoogleOAuth(input: GoogleAuthInput) {
    if (!this.config.googleOauthClientId) {
      throw new AppError('GOOGLE_NOT_CONFIGURED', 'Google sign-in is not configured', 503);
    }

    let tokenInfo: {
      aud?: string;
      email?: string;
      sub?: string;
      name?: string;
      iss?: string;
      email_verified?: string | boolean;
    };
    try {
      const res = await fetch(
        `https://oauth2.googleapis.com/tokeninfo?id_token=${encodeURIComponent(input.idToken)}`,
      );
      if (!res.ok) throw new Error(`tokeninfo ${res.status}`);
      tokenInfo = await res.json();
    } catch (error) {
      console.error('Google token verification failed', error);
      throw new AppError('INVALID_GOOGLE_TOKEN', 'Invalid Google ID token', 401);
    }

    const verifiedEmail = tokenInfo.email?.toLowerCase();
    const verifiedGoogleId = tokenInfo.sub;
    const emailVerified =
      tokenInfo.email_verified === true || tokenInfo.email_verified === 'true';
    const validIssuer =
      tokenInfo.iss === 'accounts.google.com' ||
      tokenInfo.iss === 'https://accounts.google.com';

    if (
      tokenInfo.aud !== this.config.googleOauthClientId ||
      !validIssuer ||
      !emailVerified ||
      !verifiedEmail ||
      !verifiedGoogleId
    ) {
      throw new AppError('INVALID_GOOGLE_TOKEN', 'Invalid Google ID token', 401);
    }

    const displayName = tokenInfo.name;
    let existingUser = await this.authRepo.findByGoogleId(verifiedGoogleId);
    if (!existingUser) {
      existingUser = await this.authRepo.findByEmail(verifiedEmail);
      if (existingUser && !existingUser.googleId) {
        await this.authRepo.updateUserFields(existingUser.id, { googleId: verifiedGoogleId });
      }
    }

    const now = this.clock.nowSeconds();
    let userId: string;
    let profileId: string;
    let username: string;

    if (existingUser) {
      userId = existingUser.id;
      const primaryProfile = await this.authRepo.findPrimaryProfile(userId);
      if (primaryProfile) {
        profileId = primaryProfile.id;
        username = primaryProfile.username;
        if (primaryProfile.deactivatedAt != null) {
          await this.authRepo.reactivateProfile(profileId, now);
        }
      } else {
        const base = (displayName || verifiedEmail.split('@')[0] || 'user')
          .toLowerCase()
          .replace(/[^a-z0-9_.]/g, '')
          .slice(0, 15);
        const suffix = Math.floor(100000 + Math.random() * 900000);
        username = `${base}.${suffix}`;
        profileId = generateId();
        await this.authRepo.createProfile({
          profileId,
          userId,
          username,
          name: displayName ?? null,
          nowSec: now,
        });
      }
      const updates: { email?: string; googleId?: string } = {};
      if (!existingUser.email) updates.email = verifiedEmail;
      if (!existingUser.googleId) updates.googleId = verifiedGoogleId;
      await this.authRepo.updateUserFields(existingUser.id, updates);
    } else {
      if (!input.username || !input.password) {
        return {
          requiresSignup: true,
          email: verifiedEmail,
          name: displayName ?? null,
        };
      }
      const exists = await this.authRepo.usernameExists(input.username);
      if (exists) {
        throw new AppError('USERNAME_TAKEN', 'Username already taken', 409);
      }
      username = input.username;
      userId = generateId();
      profileId = generateId();
      const passwordHash = await hashPassword(input.password);

      await this.authRepo.createAccountWithPrimaryProfile({
        userId,
        profileId,
        username,
        passwordHash,
        email: verifiedEmail,
        googleId: verifiedGoogleId,
        name: displayName ?? null,
        nowSec: now,
      });
    }

    const jti = generateId();
    const token = await signJWT(
      { sub: userId, username, jti },
      this.config.jwtSecret,
      JWT_EXPIRES_SECONDS,
    );
    const sessionId = await this.sessions.enforceSingleSessionOnLogin({
      userId,
      newJti: jti,
      installationId: input.installationId,
      deviceName: input.deviceName,
      platform: input.platform,
      replaceSessionId: input.replaceSessionId,
    });
    const vaultSummary = await this.authRepo.findVaultSummary(userId);

    return {
      token,
      sessionId,
      profile_id: profileId,
      user: {
        id: userId,
        username,
        email: verifiedEmail,
        emailVerified: true,
        createdAt: now,
      },
      isNewUser: !existingUser,
      ...vaultSummary,
    };
  }

  private hashEmailCode(code: string): Promise<string> {
    return hmacSha256Hex(this.config.jwtSecret, `${HASH_CONTEXT}${code}`);
  }

  async issueEmailVerificationCode(
    userId: string,
    email: string,
  ): Promise<{ sent: boolean; capped?: boolean; code?: string; error?: string; reason?: string }> {
    const code = generateNumericCode(6);
    const now = this.clock.nowSeconds();
    const expiresAt = now + CODE_TTL_SECONDS;
    const codeHash = await this.hashEmailCode(code);

    const allowed = await this.authRepo.upsertVerificationCode({
      id: generateId(),
      userId,
      email,
      codeHash,
      expiresAt,
      nowSec: now,
      dayWindowSec: DAY_WINDOW_SECONDS,
      dailyLimit: DAILY_EMAIL_LIMIT,
    });

    if (!allowed) {
      return { sent: false, capped: true };
    }

    const result = await this.mail.send({
      to: email,
      subject: `Your Flexiyo verification code: ${code}`,
      text: `Your Flexiyo code is ${code}. It expires in ${CODE_TTL_SECONDS / 60} minutes.`,
      html: `<div style="font-family:sans-serif;max-width:480px">
      <h2>Verify your email</h2>
      <p>Your Flexiyo code is:</p>
      <p style="font-size:32px;font-weight:700;letter-spacing:6px;margin:12px 0">${code}</p>
      <p style="color:#666">This code expires in ${CODE_TTL_SECONDS / 60} minutes. If you didn't request it, ignore this email.</p>
    </div>`,
    });

    return {
      sent: result.ok,
      code: result.ok ? undefined : code,
      error: result.error,
      reason: result.reason,
    };
  }

  async verifyEmailCodeWithEmail(
    userId: string,
    code: string,
  ): Promise<{ ok: boolean; email?: string }> {
    const row = await this.authRepo.findVerificationCode(userId);
    if (!row || row.attempts >= MAX_CODE_ATTEMPTS || row.expiresAt < this.clock.nowSeconds()) {
      if (row && row.attempts >= MAX_CODE_ATTEMPTS) {
        await this.authRepo.deleteVerificationCode(userId);
      }
      return { ok: false };
    }

    const matches = timingSafeEqualString(await this.hashEmailCode(code), row.codeHash);
    if (matches) {
      await this.authRepo.deleteVerificationCode(userId);
      return { ok: true, email: row.email };
    }

    await this.authRepo.incrementVerificationAttempts(userId);
    return { ok: false };
  }

  async requestEmailVerification(userId: string, rawEmail: string) {
    const email = rawEmail.trim().toLowerCase();
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      throw new AppError('INVALID_EMAIL', 'Valid email address is required', 400);
    }

    const existing = await this.authRepo.findByEmail(email);
    if (existing && existing.id !== userId) {
      throw new AppError('EMAIL_TAKEN', 'Email already registered with another account', 409);
    }

    const { sent, capped, error: emailError, reason } = await this.issueEmailVerificationCode(
      userId,
      email,
    );

    if (capped) {
      throw new AppError(
        'EMAIL_DAILY_LIMIT',
        'Too many verification emails today. Try again tomorrow.',
        429,
      );
    }

    if (!sent) {
      throw new AppError('EMAIL_DELIVERY_FAILED', emailError || 'Email delivery failed', 502, {
        legacyBody: {
          error: emailError || 'Email delivery failed',
          reason: reason || 'delivery_failed',
          email,
          verified: false,
          codeSent: false,
        },
      });
    }

    return {
      message: 'Verification code sent to your email',
      email,
      verified: false,
      codeSent: true,
    };
  }

  async confirmEmailVerification(userId: string, rawCode: string) {
    const code = rawCode.trim();
    if (!/^\d{6}$/.test(code)) {
      throw new AppError('INVALID_CODE_FORMAT', 'Enter the 6-digit code from your email', 400);
    }

    const check = await this.verifyEmailCodeWithEmail(userId, code);
    if (!check.ok || !check.email) {
      throw new AppError('INVALID_CODE', 'That code is invalid or expired', 400);
    }

    await this.authRepo.updateUserFields(userId, { email: check.email.toLowerCase() });
    return {
      message: 'Email verified successfully',
      verified: true,
      email: check.email,
    };
  }
}
