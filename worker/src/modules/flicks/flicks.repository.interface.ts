import type {
  CameraView,
  FeedKeyEnvelopeItem,
  FeedScope,
  FlickQueryRow,
  MyFlickReactionRow,
} from './flicks.types.js';

export interface FlicksRepository {
  listCloseFriends(profileId: string): Promise<
    Array<{
      profile_id: string;
      username: string;
      name: string | null;
      avatar_url: string | null;
      is_close_friend: number;
    }>
  >;
  replaceCloseFriends(profileId: string, friendIds: string[], nowMs: number): Promise<void>;
  getFeedKeyEpoch(profileId: string, scope: FeedScope): Promise<number>;
  listFeedKeyTargets(
    profileId: string,
    userId: string,
    scope: FeedScope,
    epoch: number,
  ): Promise<
    Array<{
      user_id: string;
      vault_id: string;
      identity_public_key: string;
      has_envelope: number;
    }>
  >;
  publishFeedKey(params: {
    ownerProfileId: string;
    senderDeviceId: number;
    scope: FeedScope;
    epoch: number;
    envelopes: FeedKeyEnvelopeItem[];
    nowMs: number;
  }): Promise<void>;
  listUnviewedFlicks(
    viewerProfileId: string,
    viewerUserId: string,
    cutoffSec: number,
  ): Promise<FlickQueryRow[]>;
  listMyFlicksAndReactions(
    profileId: string,
    userId: string,
  ): Promise<{ flicks: FlickQueryRow[]; reactions: MyFlickReactionRow[] }>;
  insertFlick(params: {
    id: string;
    profileId: string;
    scope: FeedScope;
    cameraView: CameraView;
    caption: string | null;
    flickUrl: string;
    createdAt: number;
    encryptionVersion: number;
    keyEpoch: number;
    mediaNonce: string | null;
    mediaAuthTag: string | null;
    captionCiphertext: string | null;
    captionNonce: string | null;
    captionAuthTag: string | null;
  }): Promise<void>;
  findFlickById(flickId: string): Promise<{
    id: string;
    profile_id: string;
    created_at: number;
  } | null>;
  hasMutualFollow(viewerId: string, authorId: string): Promise<boolean>;
  findViewId(flickId: string, viewerId: string): Promise<string | null>;
  insertView(
    id: string,
    flickId: string,
    viewerId: string,
    reaction: string | null,
    nowSec: number,
  ): Promise<void>;
  updateViewReaction(viewId: string, reaction: string, nowSec: number): Promise<void>;
  updateEncryptedCaption(params: {
    flickId: string;
    captionCiphertext: string | null;
    captionNonce: string | null;
    captionAuthTag: string | null;
    keyEpoch: number;
  }): Promise<void>;
  updatePlainCaption(flickId: string, caption: string | null): Promise<void>;
  deleteFlick(flickId: string): Promise<void>;
}
