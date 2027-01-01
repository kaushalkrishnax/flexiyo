export const MAX_PUSH_TOKENS_PER_USER = 10;

export type PushPlatform = 'android' | 'ios' | 'web';

export interface PushTokenRow {
  token: string;
  platform: string;
}

export interface PushPreferencesRecord {
  pushRecieve: string | null;
  pushShowContent: string | null;
}

export interface SenderProfileSummary {
  username: string;
  name: string | null;
  avatar_url?: string | null;
}

export interface GroupPushSummary {
  name: string;
  avatar_url: string | null;
}
