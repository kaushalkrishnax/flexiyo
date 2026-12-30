import type { UpdateProfileInput } from './profiles.dto.js';
import type {
  MiniProfileItem,
  RawProfileRow,
  SuggestedProfileItem,
} from './profiles.types.js';

export interface ProfilesRepository {
  usernameExists(username: string, excludeProfileId?: string): Promise<boolean>;
  listByUser(userId: string): Promise<RawProfileRow[]>;
  getMatesCount(profileId: string): Promise<number>;
  getAccountQuota(userId: string): Promise<{ email: string | null; profileCount: number } | null>;
  createProfile(params: {
    profileId: string;
    userId: string;
    username: string;
    name: string | null;
    pronounsJson: string | null;
    bioWork: string | null;
    bioText: string | null;
    bioLinksJson: string | null;
    basedIn: string | null;
    nowSec: number;
  }): Promise<RawProfileRow | null>;
  findPublicByIdentifier(identifier: string): Promise<RawProfileRow | null>;
  resolveCallerProfileId(callerUserId: string, headerProfileId: string | null): Promise<string | null>;
  getRelationshipFlags(
    callerProfileId: string,
    targetProfileId: string,
  ): Promise<{ isFollowing: boolean; isFollowedBy: boolean; isRequested: boolean }>;
  getBlockDirections(
    callerUserId: string,
    targetUserId: string,
  ): Promise<{ isBlockedByMe: boolean; isBlockedByOther: boolean }>;
  fetchFollowPreviewsAndSuggestions(
    callerProfileId: string,
    resolvedProfileId: string,
  ): Promise<{
    initialFollowers: MiniProfileItem[];
    initialFollowing: MiniProfileItem[];
    suggestedProfiles: SuggestedProfileItem[];
  }>;
  findOwner(profileId: string): Promise<{ id: string; user_id: string; username?: string } | null>;
  updateProfile(
    profileId: string,
    data: UpdateProfileInput,
    nowSec: number,
  ): Promise<RawProfileRow | null>;
  findProfileImages(profileId: string): Promise<{
    id: string;
    user_id: string;
    username: string;
    avatar_url: string | null;
    banner_url: string | null;
  } | null>;
  setProfileImage(
    profileId: string,
    kind: 'avatars' | 'banners',
    url: string | null,
    nowSec: number,
  ): Promise<RawProfileRow | null>;
  findOwnedProfileId(profileId: string, userId: string): Promise<boolean>;
  findFollowTarget(profileId: string): Promise<{ id: string; isPrivate: boolean } | null>;
  isFollowing(followerProfileId: string, followingProfileId: string): Promise<boolean>;
  upsertFollowRequest(
    requestId: string,
    senderProfileId: string,
    receiverProfileId: string,
    nowSec: number,
  ): Promise<void>;
  addFollow(followerProfileId: string, followingProfileId: string): Promise<void>;
  removeFollowAndRequests(followerProfileId: string, followingProfileId: string): Promise<void>;
  getFollowCounts(profileId: string): Promise<{ followersCount: number; followingCount: number }>;
  removeFollower(followerProfileId: string, targetProfileId: string): Promise<void>;
  listFollowRelation(params: {
    mode: 'followers' | 'following' | 'mates';
    profileId: string;
    callerProfileId: string;
    cursorCreatedAt: number | null;
    cursorId: string | null;
    limit: number;
  }): Promise<
    Array<{
      id: string;
      username: string;
      name: string | null;
      bio_work: string | null;
      avatar_url: string | null;
      rel_created_at: number;
      is_following: number;
    }>
  >;
  resolveSessionIdForMount(
    userId: string,
    installationId: string | null,
    explicitSessionId?: number,
  ): Promise<number | null>;
  mountProfile(sessionId: number, profileId: string, nowSec: number): Promise<void>;
  unmountProfile(sessionId: number, profileId: string): Promise<void>;
  deactivateProfile(profileId: string, nowSec: number): Promise<void>;
  reactivateProfile(profileId: string, nowSec: number): Promise<void>;
  setProfileDeletionScheduledAt(
    profileId: string,
    scheduledAt: number | null,
    nowSec: number,
  ): Promise<void>;
  findSourceAccountPassword(userId: string): Promise<{ id: string; password_hash: string } | null>;
  findTransferTargetAccount(targetEmailLower: string): Promise<{
    id: string;
    email: string | null;
    profile_count: number;
    max_number: number;
  } | null>;
  transferProfileToUser(
    profileId: string,
    targetUserId: string,
    nextProfileNumber: number,
    nowSec: number,
  ): Promise<void>;
}
