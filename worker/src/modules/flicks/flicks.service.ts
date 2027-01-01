import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import { generateId } from '../../ports/crypto.port.js';
import type { StorageGetResult, StoragePort } from '../../ports/storage.port.js';
import { validateKeyEnvelope } from '../keys/keys.validation.js';
import type { SocialNotifier } from '../notifications/notifications.service.js';
import type { FlicksRepository } from './flicks.repository.interface.js';
import {
  FLICK_TTL_SECONDS,
  mapFlickEnvelope,
  parseFeedScope,
  parseOptionalStr,
  parseReaction,
  type CameraView,
  type FeedKeyEnvelopeItem,
  type FeedScope,
  type MyFlickReactionRow,
} from './flicks.types.js';

export class FlicksService {
  constructor(
    private readonly flicksRepo: FlicksRepository,
    private readonly storage: StoragePort,
    private readonly clock: Clock,
    private readonly notifier?: SocialNotifier,
  ) {}

  private cutoffSec(): number {
    return this.clock.nowSeconds() - FLICK_TTL_SECONDS;
  }

  async listCloseFriends(profileId: string) {
    const rows = await this.flicksRepo.listCloseFriends(profileId);
    return {
      friends: rows.map((row) => ({
        profileId: row.profile_id,
        username: row.username,
        name: row.name,
        avatarUrl: row.avatar_url,
        isCloseFriend: row.is_close_friend === 1,
      })),
    };
  }

  async replaceCloseFriends(profileId: string, rawIds: unknown) {
    if (!Array.isArray(rawIds) || rawIds.length > 500) {
      throw new AppError('INVALID_PROFILE_IDS', 'Invalid profileIds', 400);
    }
    const cleanIds = Array.from(
      new Set(
        rawIds
          .filter((id): id is string => typeof id === 'string')
          .map((id) => id.trim())
          .filter((id) => id.length > 0 && id !== profileId),
      ),
    );
    await this.flicksRepo.replaceCloseFriends(profileId, cleanIds, this.clock.nowMs());
    return { ok: true, count: cleanIds.length };
  }

  async getFeedKeyTargets(
    profileId: string,
    userId: string,
    deviceId: number,
    rawScope: string | null,
  ) {
    const scope = parseFeedScope(rawScope);
    if (!scope) throw new AppError('INVALID_SCOPE', 'Invalid scope', 400);
    const currentEpoch = await this.flicksRepo.getFeedKeyEpoch(profileId, scope);
    const targetRows = await this.flicksRepo.listFeedKeyTargets(
      profileId,
      userId,
      scope,
      currentEpoch,
    );
    return {
      scope,
      currentEpoch,
      myDeviceId: deviceId,
      devices: targetRows.map((row) => ({
        deviceId: row.device_id,
        userId: row.user_id,
        identityPublicKey: row.identity_public_key,
        hasEnvelope: row.has_envelope === 1,
      })),
    };
  }

  async publishFeedKey(
    profileId: string,
    senderDeviceId: number,
    body: Record<string, unknown>,
  ) {
    const scope = parseFeedScope(body['scope']);
    const epoch = Number(body['epoch']);
    const rawEnvelopes = body['envelopes'];
    if (!scope || !Number.isInteger(epoch) || epoch <= 0 || !Array.isArray(rawEnvelopes)) {
      throw new AppError('INVALID_FEED_KEY', 'Invalid scope, epoch, or envelopes', 400);
    }
    if (rawEnvelopes.length === 0 || rawEnvelopes.length > 500) {
      throw new AppError('ENVELOPES_OUT_OF_RANGE', 'Envelopes count out of range', 400);
    }

    const seenDevices = new Set<number>();
    const validEnvelopes: FeedKeyEnvelopeItem[] = [];
    for (const raw of rawEnvelopes) {
      if (!raw || typeof raw !== 'object') {
        throw new AppError('INVALID_ENVELOPE', 'Invalid envelope object', 400);
      }
      const envObj = raw as Record<string, unknown>;
      const recipientDeviceId = Number(envObj['recipientDeviceId']);
      if (
        !Number.isInteger(recipientDeviceId) ||
        recipientDeviceId <= 0 ||
        !seenDevices.add(recipientDeviceId)
      ) {
        throw new AppError(
          'INVALID_RECIPIENT_DEVICE',
          'Invalid or duplicate recipientDeviceId',
          400,
        );
      }
      const err = validateKeyEnvelope(envObj);
      if (err) throw new AppError('INVALID_ENVELOPE', err, 400);
      validEnvelopes.push({
        recipientDeviceId,
        ephemeralPublicKey: envObj['ephemeralPublicKey'] as string,
        nonce: envObj['nonce'] as string,
        ciphertext: envObj['ciphertext'] as string,
        mac: envObj['mac'] as string,
      });
    }

    await this.flicksRepo.publishFeedKey({
      ownerProfileId: profileId,
      senderDeviceId,
      scope,
      epoch,
      envelopes: validEnvelopes,
      nowMs: this.clock.nowMs(),
    });
    return { ok: true, scope, epoch, count: validEnvelopes.length };
  }

  async listFlicks(viewerProfileId: string, deviceId: number) {
    const results = await this.flicksRepo.listUnviewedFlicks(
      viewerProfileId,
      deviceId,
      this.cutoffSec(),
    );
    return {
      flicks: results.map((row) => ({
        id: row.id,
        profileId: row.profile_id,
        scope: row.scope,
        username: row.username,
        name: row.name,
        avatarUrl: row.avatar_url,
        cameraView: row.camera_view,
        caption: row.caption,
        flickUrl: row.flick_url,
        createdAt: row.created_at,
        encryptionVersion: row.encryption_version,
        keyEpoch: row.key_epoch,
        mediaNonce: row.media_nonce,
        mediaAuthTag: row.media_auth_tag,
        captionCiphertext: row.caption_ciphertext,
        captionNonce: row.caption_nonce,
        captionAuthTag: row.caption_auth_tag,
        vaultId: row.vault_id,
        keyEnvelope: mapFlickEnvelope(row),
      })),
    };
  }

  async listMyFlicks(profileId: string, deviceId: number) {
    const { flicks: myFlicks, reactions: reactionRows } =
      await this.flicksRepo.listMyFlicksAndReactions(profileId, deviceId);

    const byFlick = new Map<string, MyFlickReactionRow[]>();
    for (const r of reactionRows) {
      const list = byFlick.get(r.flick_id);
      if (list) list.push(r);
      else byFlick.set(r.flick_id, [r]);
    }

    return {
      flicks: myFlicks.map((row) => {
        const list = byFlick.get(row.id) ?? [];
        const counts = new Map<string, number>();
        for (const item of list) {
          const emoji = item.viewer_reaction;
          if (!emoji) continue;
          counts.set(emoji, (counts.get(emoji) ?? 0) + 1);
        }

        let topEmoji: string | null = null;
        let topCount = 0;
        for (const [emoji, count] of counts) {
          if (count > topCount) {
            topEmoji = emoji;
            topCount = count;
          }
        }

        const sortedReactions = [...list]
          .sort((a, b) => {
            const ca = counts.get(a.viewer_reaction ?? '') ?? 0;
            const cb = counts.get(b.viewer_reaction ?? '') ?? 0;
            if (cb !== ca) return cb - ca;
            return b.viewed_at - a.viewed_at;
          })
          .map((item) => ({
            profileId: item.viewer_id,
            username: item.username,
            name: item.name,
            avatarUrl: item.avatar_url,
            emoji: item.viewer_reaction!,
            reactedAt: item.viewed_at,
          }));

        return {
          id: row.id,
          profileId: row.profile_id,
          scope: row.scope,
          username: row.username,
          name: row.name,
          avatarUrl: row.avatar_url,
          cameraView: row.camera_view,
          caption: row.caption,
          flickUrl: row.flick_url,
          createdAt: row.created_at,
          encryptionVersion: row.encryption_version,
          keyEpoch: row.key_epoch,
          mediaNonce: row.media_nonce,
          mediaAuthTag: row.media_auth_tag,
          captionCiphertext: row.caption_ciphertext,
          captionNonce: row.caption_nonce,
          captionAuthTag: row.caption_auth_tag,
          keyEnvelope: mapFlickEnvelope(row),
          topReaction:
            topEmoji != null && topCount > 0 ? { emoji: topEmoji, count: topCount } : null,
          reactions: sortedReactions,
        };
      }),
    };
  }

  async createFlick(params: {
    id: string;
    profileId: string;
    scope: FeedScope;
    cameraView: CameraView;
    caption: string | null;
    flickUrl: string;
    encryptionVersion: number;
    keyEpoch: number;
    mediaNonce: string | null;
    mediaAuthTag: string | null;
    captionCiphertext: string | null;
    captionNonce: string | null;
    captionAuthTag: string | null;
    mediaBytes?: ArrayBuffer;
    mediaMimeType?: string;
  }) {
    if (
      params.encryptionVersion === 2 &&
      (!Number.isInteger(params.keyEpoch) ||
        params.keyEpoch <= 0 ||
        !params.mediaNonce ||
        !params.mediaAuthTag)
    ) {
      throw new AppError('INVALID_E2EE_FLICK', 'Invalid E2EE flick metadata', 400);
    }

    if (params.mediaBytes) {
      await this.storage.put(`flicks/${params.profileId}/${params.id}`, params.mediaBytes, {
        httpMetadata: { contentType: params.mediaMimeType || 'image/jpeg' },
      });
    }

    const createdAt = this.clock.nowSeconds();
    await this.flicksRepo.insertFlick({
      id: params.id,
      profileId: params.profileId,
      scope: params.scope,
      cameraView: params.cameraView,
      caption: params.caption,
      flickUrl: params.flickUrl,
      createdAt,
      encryptionVersion: params.encryptionVersion,
      keyEpoch: params.keyEpoch,
      mediaNonce: params.mediaNonce,
      mediaAuthTag: params.mediaAuthTag,
      captionCiphertext: params.captionCiphertext,
      captionNonce: params.captionNonce,
      captionAuthTag: params.captionAuthTag,
    });

    if (this.notifier) {
      await this.notifier.notifyFlickShared({
        actorProfileId: params.profileId,
        scope: params.scope,
        flickId: params.id,
      });
    }

    return {
      id: params.id,
      profileId: params.profileId,
      scope: params.scope,
      cameraView: params.cameraView,
      caption: params.caption,
      flickUrl: params.flickUrl,
      createdAt,
      encryptionVersion: params.encryptionVersion,
      keyEpoch: params.keyEpoch,
      mediaNonce: params.mediaNonce,
      mediaAuthTag: params.mediaAuthTag,
      captionCiphertext: params.captionCiphertext,
      captionNonce: params.captionNonce,
      captionAuthTag: params.captionAuthTag,
    };
  }

  async getFlickMedia(flickId: string, viewerProfileId: string): Promise<StorageGetResult> {
    const flick = await this.flicksRepo.findFlickById(flickId);
    if (!flick) throw new AppError('FLICK_NOT_FOUND', 'Flick not found', 404);

    if (flick.profile_id !== viewerProfileId) {
      if (flick.created_at < this.cutoffSec()) {
        throw new AppError('FLICK_EXPIRED', 'Flick expired', 410);
      }
      const mutual = await this.flicksRepo.hasMutualFollow(viewerProfileId, flick.profile_id);
      if (!mutual) throw new AppError('MUTUAL_FOLLOW_REQUIRED', 'Mutual follow required', 403);
      const viewId = await this.flicksRepo.findViewId(flickId, viewerProfileId);
      if (viewId != null) {
        throw new AppError('VIEW_LIMIT_REACHED', 'Flick view limit reached', 410);
      }
    }

    const object = await this.storage.get(`flicks/${flick.profile_id}/${flick.id}`);
    if (!object) throw new AppError('MEDIA_NOT_FOUND', 'Flick media not found', 404);
    return object;
  }

  async recordView(flickId: string, viewerProfileId: string, reactionRaw?: unknown) {
    const flick = await this.flicksRepo.findFlickById(flickId);
    if (!flick) throw new AppError('FLICK_NOT_FOUND', 'Flick not found', 404);
    if (flick.created_at < this.cutoffSec()) {
      throw new AppError('FLICK_EXPIRED', 'Flick expired', 410);
    }

    const mutual = await this.flicksRepo.hasMutualFollow(viewerProfileId, flick.profile_id);
    if (!mutual) throw new AppError('MUTUAL_FOLLOW_REQUIRED', 'Mutual follow required', 403);

    const parsedReaction = parseReaction(reactionRaw);
    if (!parsedReaction.ok) throw new AppError('INVALID_REACTION', 'Invalid reaction', 400);

    const existing = await this.flicksRepo.findViewId(flickId, viewerProfileId);
    if (existing) throw new AppError('VIEW_LIMIT_REACHED', 'Flick view limit reached', 410);

    await this.flicksRepo.insertView(
      generateId(),
      flickId,
      viewerProfileId,
      parsedReaction.value,
      this.clock.nowSeconds(),
    );
    if (this.notifier && parsedReaction.value && flick.profile_id !== viewerProfileId) {
      await this.notifier.notifyFlickReacted({
        actorProfileId: viewerProfileId,
        ownerProfileId: flick.profile_id,
        flickId,
        emoji: parsedReaction.value,
      });
    }
    return { ok: true, reaction: parsedReaction.value, exhausted: true };
  }

  async reactToFlick(flickId: string, viewerProfileId: string, reactionRaw: unknown) {
    const flick = await this.flicksRepo.findFlickById(flickId);
    if (!flick) throw new AppError('FLICK_NOT_FOUND', 'Flick not found', 404);
    if (flick.created_at < this.cutoffSec()) {
      throw new AppError('FLICK_EXPIRED', 'Flick expired', 410);
    }

    const mutual = await this.flicksRepo.hasMutualFollow(viewerProfileId, flick.profile_id);
    if (!mutual) throw new AppError('MUTUAL_FOLLOW_REQUIRED', 'Mutual follow required', 403);

    const parsedReaction = parseReaction(reactionRaw);
    if (!parsedReaction.ok || !parsedReaction.value) {
      throw new AppError('INVALID_REACTION', 'Reaction emoji is required', 400);
    }

    const now = this.clock.nowSeconds();
    const existing = await this.flicksRepo.findViewId(flickId, viewerProfileId);
    if (existing) {
      await this.flicksRepo.updateViewReaction(existing, parsedReaction.value, now);
    } else {
      await this.flicksRepo.insertView(
        generateId(),
        flickId,
        viewerProfileId,
        parsedReaction.value,
        now,
      );
    }
    if (this.notifier && flick.profile_id !== viewerProfileId) {
      await this.notifier.notifyFlickReacted({
        actorProfileId: viewerProfileId,
        ownerProfileId: flick.profile_id,
        flickId,
        emoji: parsedReaction.value,
      });
    }
    return { ok: true, reaction: parsedReaction.value };
  }

  async updateFlick(flickId: string, profileId: string, body: Record<string, unknown>) {
    const flick = await this.flicksRepo.findFlickById(flickId);
    if (!flick) throw new AppError('FLICK_NOT_FOUND', 'Flick not found', 404);
    if (flick.created_at < this.cutoffSec()) {
      throw new AppError('FLICK_EXPIRED', 'Flick expired', 410);
    }
    if (flick.profile_id !== profileId) {
      throw new AppError('FORBIDDEN', 'Forbidden', 403);
    }

    if (
      body.captionCiphertext !== undefined ||
      body.captionNonce !== undefined ||
      body.captionAuthTag !== undefined
    ) {
      await this.flicksRepo.updateEncryptedCaption({
        flickId,
        captionCiphertext: parseOptionalStr(body.captionCiphertext, 1024),
        captionNonce: parseOptionalStr(body.captionNonce, 128),
        captionAuthTag: parseOptionalStr(body.captionAuthTag, 128),
        keyEpoch: Number(body.keyEpoch ?? 0),
      });
      return { ok: true };
    }

    const rawCaption = typeof body.caption === 'string' ? body.caption.trim() : '';
    const caption = rawCaption.length > 0 ? rawCaption.slice(0, 60) : null;
    await this.flicksRepo.updatePlainCaption(flickId, caption);
    return { ok: true, caption };
  }

  async deleteFlick(flickId: string, profileId: string) {
    const flick = await this.flicksRepo.findFlickById(flickId);
    if (!flick) throw new AppError('FLICK_NOT_FOUND', 'Flick not found', 404);
    if (flick.created_at < this.cutoffSec()) {
      throw new AppError('FLICK_EXPIRED', 'Flick expired', 410);
    }
    if (flick.profile_id !== profileId) {
      throw new AppError('FORBIDDEN', 'Forbidden', 403);
    }
    await this.flicksRepo.deleteFlick(flickId);
    await this.storage.delete(`flicks/${profileId}/${flickId}`).catch(() => {});
    return { ok: true };
  }
}
