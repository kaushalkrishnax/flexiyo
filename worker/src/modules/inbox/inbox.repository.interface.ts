import type { InboxFlickRow, ProfileSummary } from './inbox.types.js';

export interface InboxRepository {
  fetchProfilesMap(profileIds: Iterable<string>): Promise<Record<string, ProfileSummary>>;
  listUnviewedFlicks(profileId: string, cutoffSec: number, limit: number): Promise<InboxFlickRow[]>;
  findLatestFlickReactionAt(profileId: string): Promise<number>;
  hasPendingNotifications(profileId: string): Promise<boolean>;
  findPrimaryVaultId(userId: string): Promise<string | null>;
}
