import { AppError } from '../../core/app-error.js';
import { utcDayString, type Clock } from '../../core/clock.js';
import type { AppConfig } from '../../core/config.js';
import type { AiModerationPort } from '../../ports/ai.port.js';
import { generateId, verifyPassword } from '../../ports/crypto.port.js';
import type { RealtimePort } from '../../ports/realtime.port.js';
import type { StorageGetResult, StoragePort } from '../../ports/storage.port.js';
import type { LimitsService } from '../limits/limits.service.js';
import type { CreateProfileInput, UpdateProfileInput } from './profiles.dto.js';
import type { ProfilesRepository } from './profiles.repository.interface.js';
import {
  PROFILE_USERNAME_REGEX,
  extractProfileR2KeyFromUrl,
  mapPublicProfile,
  mapSelfProfile,
} from './profiles.types.js';

export interface ProfileSessionRevoker {
  revokeAndDisconnectAllSessions(userId: string): Promise<void>;
}

export interface ProfileRequestPushDispatcher {
  sendRequestPush(params: {
    senderProfileId: string;
    receiverProfileId: string;
    requestId: string;
    requestType: 'follow' | 'message';
  }): Promise<void>;
}

export class ProfilesService {
  constructor(
    private readonly profilesRepo: ProfilesRepository,
    private readonly limitsService: LimitsService,
    private readonly aiModeration: AiModerationPort,
    private readonly storage: StoragePort,
    private readonly realtime: RealtimePort,
    private readonly sessionRevoker: ProfileSessionRevoker,
    private readonly pushDispatcher: ProfileRequestPushDispatcher,
    private readonly config: Pick<AppConfig, 'userWorkersAiPerDayLimit'>,
    private readonly clock: Clock,
  ) {}

  async checkUsernameAvailable(rawUsername: string, excludeProfileId: string) {
    const username = rawUsername.trim();
    if (!PROFILE_USERNAME_REGEX.test(username)) {
      return {
        available: false,
        message:
          'Username must be 3-24 characters using lowercase letters, numbers, dots, or underscores.',
      };
    }
    if (username.startsWith('.') || username.endsWith('.')) {
      return {
        available: false,
        message: 'Username cannot start or end with a dot.',
      };
    }
    const exists = await this.profilesRepo.usernameExists(
      username,
      excludeProfileId.trim() || undefined,
    );
    if (exists) {
      return {
        available: false,
        message: `The username @${username} is not available.`,
      };
    }
    return { available: true, message: 'Username is available' };
  }

  async getProfileMedia(
    kind: string,
    profileId: string,
    filename: string,
    ifNoneMatch: string | null,
  ): Promise<StorageGetResult> {
    if (
      (kind !== 'avatars' && kind !== 'banners') ||
      !filename.endsWith('.webp') ||
      profileId.includes('..') ||
      filename.includes('..')
    ) {
      throw new AppError('INVALID_MEDIA_PATH', 'Invalid media path', 400);
    }
    const r2Key = `${kind}/${profileId}/${filename}`;
    const obj = await this.storage.get(
      r2Key,
      ifNoneMatch ? { onlyIf: { etagDoesNotMatch: ifNoneMatch } } : undefined,
    );
    if (!obj) {
      throw new AppError('MEDIA_NOT_FOUND', 'Media not found', 404);
    }
    return obj;
  }

  async listMyProfiles(userId: string) {
    const rows = await this.profilesRepo.listByUser(userId);
    const profiles = await Promise.all(
      rows.map(async (row) => {
        const matesCount = await this.profilesRepo.getMatesCount(row.id);
        return mapSelfProfile(row, matesCount);
      }),
    );
    return { profiles };
  }

  async createProfile(userId: string, data: CreateProfileInput) {
    const quota = await this.profilesRepo.getAccountQuota(userId);
    if (!quota) throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);

    const hasEmail = Boolean(quota.email && quota.email.trim().length > 0);
    const maxProfiles = hasEmail ? 3 : 1;
    if (quota.profileCount >= maxProfiles) {
      const msg = hasEmail
        ? 'Maximum of 3 profiles per verified account reached'
        : 'Verify your primary email to create up to 3 profiles';
      throw new AppError('PROFILE_QUOTA_EXCEEDED', msg, 403, {
        legacyBody: { error: msg, code: 'PROFILE_QUOTA_EXCEEDED', maxProfiles },
      });
    }

    const exists = await this.profilesRepo.usernameExists(data.username);
    if (exists) throw new AppError('USERNAME_TAKEN', 'Username already taken', 409);

    const inserted = await this.profilesRepo.createProfile({
      profileId: generateId(),
      userId,
      username: data.username,
      name: data.name ?? null,
      pronounsJson: data.pronouns ? JSON.stringify(data.pronouns) : null,
      bioWork: data.bio_work ?? null,
      bioText: data.bio_text ?? null,
      bioLinksJson: data.bio_links ? JSON.stringify(data.bio_links) : null,
      basedIn: data.based_in ?? null,
      nowSec: this.clock.nowSeconds(),
    });
    if (!inserted) throw new AppError('CREATE_FAILED', 'Failed to create profile', 500);
    return mapSelfProfile(inserted, 0);
  }

  async getPublicProfile(params: {
    identifier: string;
    callerUserId: string | null;
    headerProfileId: string | null;
  }) {
    const row = await this.profilesRepo.findPublicByIdentifier(params.identifier);
    if (!row) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);

    const resolvedProfileId = row.id;
    let callerProfileId: string | null = null;
    let isFollowing = false;
    let isFollowedBy = false;
    let isRequested = false;
    let matesCount: number;

    const matesPromise = this.profilesRepo.getMatesCount(resolvedProfileId);
    if (params.callerUserId) {
      callerProfileId = await this.profilesRepo.resolveCallerProfileId(
        params.callerUserId,
        params.headerProfileId,
      );
      if (callerProfileId && callerProfileId !== resolvedProfileId) {
        const [flags, resolvedMates] = await Promise.all([
          this.profilesRepo.getRelationshipFlags(callerProfileId, resolvedProfileId),
          matesPromise,
        ]);
        isFollowing = flags.isFollowing;
        isFollowedBy = flags.isFollowedBy;
        isRequested = flags.isRequested;
        matesCount = resolvedMates;
      } else {
        matesCount = await matesPromise;
      }
    } else {
      matesCount = await matesPromise;
    }

    const isOwn = callerProfileId === resolvedProfileId;
    const isDeactivated = row.deactivated_at != null;
    let isBlockedByMe = false;
    let isBlockedByOther = false;
    if (!isOwn && params.callerUserId && row.user_id) {
      const blocks = await this.profilesRepo.getBlockDirections(params.callerUserId, row.user_id);
      isBlockedByMe = blocks.isBlockedByMe;
      isBlockedByOther = blocks.isBlockedByOther;
    }

    // Hide the profile from the blocked user while letting the blocker view it to unblock.
    const isAvailable = !(isDeactivated || isBlockedByOther);
    if (!isOwn && !isAvailable) {
      return { id: row.id, is_available: false };
    }

    const canViewFollowLists =
      Boolean(callerProfileId) && (!Boolean(row.is_private) || isOwn || isFollowing);

    let extras: Record<string, unknown> = {};
    if (canViewFollowLists && callerProfileId) {
      const previews = await this.profilesRepo.fetchFollowPreviewsAndSuggestions(
        callerProfileId,
        resolvedProfileId,
      );
      extras = {
        initial_followers: previews.initialFollowers,
        initial_following: previews.initialFollowing,
        suggested_profiles: previews.suggestedProfiles,
      };
    }

    const canViewBanner = !Boolean(row.is_private) || isOwn || (isFollowing && isFollowedBy);
    return {
      ...mapPublicProfile(row, {
        is_following: isFollowing,
        is_followed_by: isFollowedBy,
        is_requested: isRequested,
        mates_count: matesCount,
      }),
      banner_url: canViewBanner ? (row.banner_url ?? null) : null,
      is_available: isAvailable,
      ...(isBlockedByMe ? { is_blocked_by_me: true } : {}),
      can_view_follow_lists: canViewFollowLists,
      ...extras,
    };
  }

  async updateProfile(userId: string, profileId: string, data: UpdateProfileInput) {
    const owner = await this.profilesRepo.findOwner(profileId);
    if (!owner) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (owner.user_id !== userId) throw new AppError('FORBIDDEN', 'Forbidden', 403);

    if (data.username !== undefined) {
      const conflict = await this.profilesRepo.usernameExists(data.username, profileId);
      if (conflict) throw new AppError('USERNAME_TAKEN', 'Username already taken', 409);
    }

    const updated = await this.profilesRepo.updateProfile(
      profileId,
      data,
      this.clock.nowSeconds(),
    );
    if (!updated) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    const matesCount = await this.profilesRepo.getMatesCount(profileId);
    return mapPublicProfile(updated, { is_following: false, mates_count: matesCount });
  }

  async uploadProfileImage(params: {
    userId: string;
    profileId: string;
    kind: 'avatars' | 'banners';
    origin: string;
    bytes: Uint8Array;
  }): Promise<{ body: Record<string, unknown>; oldKeyToDelete: string | null }> {
    const existing = await this.profilesRepo.findProfileImages(params.profileId);
    if (!existing) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (existing.user_id !== params.userId) throw new AppError('FORBIDDEN', 'Forbidden', 403);

    if (!this.aiModeration.isConfigured()) {
      throw new AppError('AI_NOT_CONFIGURED', 'Image safety service is not configured', 503);
    }
    const day = utcDayString(this.clock.now());
    const neuronCap = this.config.userWorkersAiPerDayLimit;
    const usedBefore = await this.limitsService.getUsed('ai_neurons', params.userId, day);
    if (usedBefore >= neuronCap) {
      throw new AppError(
        'AI_LIMIT_REACHED',
        `Daily AI limit reached (${neuronCap} neurons/day). Come back tomorrow!`,
        429,
      );
    }

    let moderation;
    try {
      moderation = await this.aiModeration.checkImageSafety(
        params.bytes,
        'image/webp',
        params.kind === 'avatars' ? 'profile avatar image' : 'profile banner image',
      );
    } catch (error) {
      console.error('Image safety moderation failed:', error);
      throw new AppError(
        'AI_UNAVAILABLE',
        'Image safety check unavailable; please try again',
        503,
      );
    }

    await this.limitsService.addUsage('ai_neurons', params.userId, day, moderation.neurons);
    if (!moderation.safe) {
      throw new AppError(
        'UNSAFE_IMAGE',
        moderation.reason || 'Image rejected by safety check',
        422,
      );
    }

    const ts = this.clock.nowMs();
    const r2Key = `${params.kind}/${params.profileId}/${ts}.webp`;
    await this.storage.put(r2Key, params.bytes, {
      httpMetadata: { contentType: 'image/webp' },
    });

    const previousUrl = params.kind === 'avatars' ? existing.avatar_url : existing.banner_url;
    const oldKey = extractProfileR2KeyFromUrl(previousUrl, `${params.kind}/${params.profileId}/`);
    const assetUrl = `${params.origin}/api/profiles/media/${r2Key}?v=${ts}`;

    const updated = await this.profilesRepo.setProfileImage(
      params.profileId,
      params.kind,
      assetUrl,
      this.clock.nowSeconds(),
    );
    if (!updated) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    const matesCount = await this.profilesRepo.getMatesCount(params.profileId);

    return {
      body: {
        profile: mapPublicProfile(updated, { is_following: false, mates_count: matesCount }),
        url: assetUrl,
      },
      oldKeyToDelete: oldKey && oldKey !== r2Key ? oldKey : null,
    };
  }

  async deleteProfileImage(params: {
    userId: string;
    profileId: string;
    kind: 'avatars' | 'banners';
  }): Promise<{ body: Record<string, unknown>; oldKeyToDelete: string | null }> {
    const existing = await this.profilesRepo.findProfileImages(params.profileId);
    if (!existing) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (existing.user_id !== params.userId) throw new AppError('FORBIDDEN', 'Forbidden', 403);

    const previousUrl = params.kind === 'avatars' ? existing.avatar_url : existing.banner_url;
    const updated = await this.profilesRepo.setProfileImage(
      params.profileId,
      params.kind,
      null,
      this.clock.nowSeconds(),
    );
    if (!updated) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);

    const oldKey = extractProfileR2KeyFromUrl(previousUrl, `${params.kind}/${params.profileId}/`);
    const matesCount = await this.profilesRepo.getMatesCount(params.profileId);
    return {
      body: {
        profile: mapPublicProfile(updated, { is_following: false, mates_count: matesCount }),
      },
      oldKeyToDelete: oldKey,
    };
  }

  async setFollowState(params: {
    userId: string;
    callerProfileId: string;
    targetProfileId: string;
    follow: boolean;
  }) {
    if (!params.callerProfileId) {
      throw new AppError('MISSING_PROFILE_ID', 'X-Profile-Id header is required', 400);
    }
    const ownsCaller = await this.profilesRepo.findOwnedProfileId(
      params.callerProfileId,
      params.userId,
    );
    if (!ownsCaller) {
      throw new AppError('INVALID_PROFILE_ID', 'Invalid or unauthorized X-Profile-Id', 403);
    }
    if (params.callerProfileId === params.targetProfileId) {
      throw new AppError('SELF_FOLLOW', 'Cannot follow yourself', 400);
    }

    const target = await this.profilesRepo.findFollowTarget(params.targetProfileId);
    if (!target) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);

    let isFollowing = params.follow;
    let isRequested = false;

    if (params.follow) {
      const alreadyFollowing = await this.profilesRepo.isFollowing(
        params.callerProfileId,
        params.targetProfileId,
      );
      if (!alreadyFollowing && target.isPrivate) {
        const requestId = generateId();
        await this.profilesRepo.upsertFollowRequest(
          requestId,
          params.callerProfileId,
          params.targetProfileId,
          this.clock.nowSeconds(),
        );
        await this.pushDispatcher.sendRequestPush({
          senderProfileId: params.callerProfileId,
          receiverProfileId: params.targetProfileId,
          requestId,
          requestType: 'follow',
        });
        isFollowing = false;
        isRequested = true;
      } else {
        await this.profilesRepo.addFollow(params.callerProfileId, params.targetProfileId);
      }
    } else {
      await this.profilesRepo.removeFollowAndRequests(
        params.callerProfileId,
        params.targetProfileId,
      );
    }

    const [counts, matesCount] = await Promise.all([
      this.profilesRepo.getFollowCounts(params.targetProfileId),
      this.profilesRepo.getMatesCount(params.targetProfileId),
    ]);

    return {
      is_following: isFollowing,
      is_requested: isRequested,
      followers_count: counts.followersCount,
      following_count: counts.followingCount,
      mates_count: matesCount,
    };
  }

  async removeFollower(userId: string, callerProfileId: string, followerProfileId: string) {
    if (!callerProfileId) {
      throw new AppError('MISSING_PROFILE_ID', 'X-Profile-Id header is required', 400);
    }
    const ownsCaller = await this.profilesRepo.findOwnedProfileId(callerProfileId, userId);
    if (!ownsCaller) {
      throw new AppError('INVALID_PROFILE_ID', 'Invalid or unauthorized X-Profile-Id', 403);
    }
    await this.profilesRepo.removeFollower(followerProfileId, callerProfileId);
    return { removed: true, is_followed_by: false };
  }

  async listFollowRelation(params: {
    mode: 'followers' | 'following' | 'mates';
    profileId: string;
    callerUserId: string | null;
    headerProfileId: string | null;
    limit: number;
    cursorRaw: string | null;
  }) {
    const callerProfileId = params.callerUserId
      ? await this.profilesRepo.resolveCallerProfileId(params.callerUserId, params.headerProfileId)
      : null;
    if (!callerProfileId) {
      throw new AppError('AUTH_REQUIRED', 'Authentication required', 401);
    }

    const target = await this.profilesRepo.findFollowTarget(params.profileId);
    if (!target) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (target.isPrivate && callerProfileId !== params.profileId) {
      const followsTarget = await this.profilesRepo.isFollowing(callerProfileId, params.profileId);
      if (!followsTarget) {
        throw new AppError(
          'FOLLOW_REQUIRED',
          'Follow this private account to see their lists',
          403,
        );
      }
    }

    let cursorCreatedAt: number | null = null;
    let cursorId: string | null = null;
    if (params.cursorRaw) {
      const parts = params.cursorRaw.split(':');
      const ts = Number(parts[0]);
      if (Number.isFinite(ts) && parts[1]) {
        cursorCreatedAt = ts;
        cursorId = parts[1];
      }
    }

    const rows = await this.profilesRepo.listFollowRelation({
      mode: params.mode,
      profileId: params.profileId,
      callerProfileId,
      cursorCreatedAt,
      cursorId,
      limit: params.limit + 1,
    });

    const hasMore = rows.length > params.limit;
    const page = hasMore ? rows.slice(0, params.limit) : rows;
    const last = page[page.length - 1];
    const nextCursor = hasMore && last ? `${last.rel_created_at}:${last.id}` : null;

    return {
      profiles: page.map((r) => ({
        id: r.id,
        username: r.username,
        name: r.name ?? null,
        bio_work: r.bio_work ?? null,
        avatar_url: r.avatar_url ?? null,
        is_following: r.is_following === 1,
      })),
      next_cursor: nextCursor,
    };
  }

  async mountProfile(params: {
    userId: string;
    profileId: string;
    installationId: string | null;
    explicitSessionId?: number;
  }) {
    const owner = await this.profilesRepo.findOwner(params.profileId);
    if (!owner) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (owner.user_id !== params.userId) throw new AppError('FORBIDDEN', 'Forbidden', 403);

    const sessionId = await this.profilesRepo.resolveSessionIdForMount(
      params.userId,
      params.installationId,
      params.explicitSessionId,
    );
    if (!sessionId) throw new AppError('SESSION_NOT_FOUND', 'Active session not found', 404);

    await this.profilesRepo.mountProfile(sessionId, params.profileId, this.clock.nowSeconds());
    return { mounted: true, profile_id: params.profileId, session_id: sessionId };
  }

  async unmountProfile(params: {
    userId: string;
    profileId: string;
    installationId: string | null;
    explicitSessionId?: number;
  }) {
    const owner = await this.profilesRepo.findOwner(params.profileId);
    if (!owner) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (owner.user_id !== params.userId) throw new AppError('FORBIDDEN', 'Forbidden', 403);

    const sessionId = await this.profilesRepo.resolveSessionIdForMount(
      params.userId,
      params.installationId,
      params.explicitSessionId,
    );
    if (!sessionId) throw new AppError('SESSION_NOT_FOUND', 'Active session not found', 404);

    await this.profilesRepo.unmountProfile(sessionId, params.profileId);
    return { mounted: false, profile_id: params.profileId, session_id: sessionId };
  }

  async deactivateProfile(userId: string, profileId: string) {
    const owner = await this.profilesRepo.findOwner(profileId);
    if (!owner) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (owner.user_id !== userId) throw new AppError('FORBIDDEN', 'Forbidden', 403);

    const now = this.clock.nowSeconds();
    await this.profilesRepo.deactivateProfile(profileId, now);
    await this.sessionRevoker.revokeAndDisconnectAllSessions(owner.user_id);
    try {
      await this.realtime.notifyInboxes([owner.user_id], () => [
        {
          type: 'session_revoked',
          profileId,
          userId: owner.user_id,
          reason: 'deactivated',
        },
      ]);
    } catch {
      // Best effort inbox revocation notice.
    }
    return { profile_id: profileId, deactivated_at: now, is_available: false };
  }

  async reactivateProfile(userId: string, profileId: string) {
    const owner = await this.profilesRepo.findOwner(profileId);
    if (!owner) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (owner.user_id !== userId) throw new AppError('FORBIDDEN', 'Forbidden', 403);

    await this.profilesRepo.reactivateProfile(profileId, this.clock.nowSeconds());
    return { profile_id: profileId, deactivated_at: null };
  }

  async scheduleDeletion(userId: string, profileId: string) {
    const owner = await this.profilesRepo.findOwner(profileId);
    if (!owner) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (owner.user_id !== userId) throw new AppError('FORBIDDEN', 'Forbidden', 403);

    const now = this.clock.nowSeconds();
    const scheduledAt = now + 30 * 86_400;
    await this.profilesRepo.setProfileDeletionScheduledAt(profileId, scheduledAt, now);
    return { profile_id: profileId, deletion_scheduled_at: scheduledAt };
  }

  async cancelDeletion(userId: string, profileId: string) {
    const owner = await this.profilesRepo.findOwner(profileId);
    if (!owner) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (owner.user_id !== userId) throw new AppError('FORBIDDEN', 'Forbidden', 403);

    await this.profilesRepo.setProfileDeletionScheduledAt(
      profileId,
      null,
      this.clock.nowSeconds(),
    );
    return { profile_id: profileId, deletion_scheduled_at: null };
  }

  async transferProfile(params: {
    userId: string;
    profileId: string;
    targetEmailRaw: string;
    password: string;
  }) {
    const targetEmail = params.targetEmailRaw.trim().toLowerCase();
    if (!targetEmail || !params.password) {
      throw new AppError(
        'MISSING_FIELDS',
        'Target account email and your password are required',
        400,
      );
    }

    const sourceAccount = await this.profilesRepo.findSourceAccountPassword(params.userId);
    if (!sourceAccount) throw new AppError('ACCOUNT_NOT_FOUND', 'Account not found', 404);
    if (!sourceAccount.password_hash) {
      throw new AppError(
        'PASSWORD_REQUIRED',
        'Set an account password before transferring profiles',
        400,
      );
    }
    const passwordOk = await verifyPassword(params.password, sourceAccount.password_hash);
    if (!passwordOk) throw new AppError('INVALID_PASSWORD', 'Invalid password', 401);

    const profile = await this.profilesRepo.findOwner(params.profileId);
    if (!profile) throw new AppError('PROFILE_NOT_FOUND', 'Profile not found', 404);
    if (profile.user_id !== params.userId) throw new AppError('FORBIDDEN', 'Forbidden', 403);

    const targetAccount = await this.profilesRepo.findTransferTargetAccount(targetEmail);
    if (!targetAccount) throw new AppError('TARGET_NOT_FOUND', 'Target account not found', 404);
    if (targetAccount.id === params.userId) {
      throw new AppError('SAME_ACCOUNT', 'Profile already belongs to this account', 400);
    }
    if (!targetAccount.email || targetAccount.email.trim().length === 0) {
      throw new AppError(
        'TARGET_EMAIL_UNVERIFIED',
        'Target account primary email must be verified',
        403,
      );
    }
    if (targetAccount.profile_count >= 3) {
      throw new AppError(
        'TARGET_QUOTA_EXCEEDED',
        'Target account has reached the maximum of 3 profiles',
        409,
      );
    }

    await this.profilesRepo.transferProfileToUser(
      params.profileId,
      targetAccount.id,
      targetAccount.max_number + 1,
      this.clock.nowSeconds(),
    );
    return {
      transferred: true,
      profile_id: params.profileId,
      target_user_id: targetAccount.id,
    };
  }
}
