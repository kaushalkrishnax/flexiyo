export const VALID_NOTIFICATION_MODES = new Set(['everyone', 'followers', 'disabled']);

export interface UserMeRecord {
  id: string;
  profile_id: string | null;
  username: string | null;
  email: string | null;
  created_at: number;
}

export interface UserNotificationPrefs {
  receiveMode: string;
  showContentMode: string;
}

export interface UserSearchResult {
  id: string;
  profile_id: string;
  username: string;
  name: string | null;
  avatar_url: string | null;
}
