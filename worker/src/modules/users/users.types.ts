export const VALID_NOTIFICATION_MODES = new Set(['everyone', 'followers', 'disabled']);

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
