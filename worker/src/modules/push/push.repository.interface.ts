import type {
  GroupPushSummary,
  PushPlatform,
  PushPreferencesRecord,
  PushTokenRow,
  SenderProfileSummary,
} from './push.types.js';

export interface PushRepository {
  registerToken(params: {
    id: string;
    userId: string;
    token: string;
    platform: PushPlatform;
    sessionId: number | null;
    nowSec: number;
    maxTokens: number;
  }): Promise<boolean>;
  unregisterToken(userId: string, token: string): Promise<void>;
  deleteTokenByValue(token: string): Promise<void>;
  listTokensForUser(userId: string, limit: number): Promise<PushTokenRow[]>;
  listWebTokensForUser(userId: string, limit?: number): Promise<string[]>;
  listMobileTokensForUser(userId: string, limit: number): Promise<string[]>;
  findProfileUserId(profileId: string): Promise<string | null>;
  findPreferences(userId: string): Promise<PushPreferencesRecord | null>;
  isFollower(followerProfileId: string, followingProfileId: string): Promise<boolean>;
  findSenderProfile(profileId: string): Promise<SenderProfileSummary | null>;
  findGroupSummary(groupId: string): Promise<GroupPushSummary | null>;
}
