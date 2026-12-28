import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import type { AppConfig } from '../../core/config.js';
import {
  generateId,
  generateRandomToken,
  sha256Hex,
  timingSafeEqualString,
  verifyPassword,
} from '../../ports/crypto.port.js';
import type { MailPort } from '../../ports/mail.port.js';
import type { PresignPort } from '../../ports/presign.port.js';
import type { StoragePort } from '../../ports/storage.port.js';
import { parseKdfParams } from '../key-vault/key-vault.types.js';
import type { DataExportRepository } from './data-export.repository.interface.js';
import {
  extractMediaItemsFromPayload,
  formatExportFilename,
  toExportJobPublicDto,
  type ExportJobPublicDto,
  type ExportJobRecord,
  type ExportMediaItem,
  type ExportMessageRow,
} from './data-export.types.js';
import {
  ResumableR2ZipWriter,
  ZIP_PART_SIZE_BYTES,
  type ZipCheckpointState,
} from './zip-stream.js';

export const EXPORT_MESSAGE_PAGE_SIZE = 500;
export const EXPORT_GATE_TTL_SECONDS = 24 * 3600;
export const EXPORT_MIN_R2_RETENTION_SECONDS = 48 * 3600;
export const EXPORT_PRESIGN_TTL_SECONDS = 1800;
export const EXPORT_GATE_MAX_FAILED_ATTEMPTS = 5;
export const EXPORT_GATE_LOCK_SECONDS = 15 * 60;
const EXPORT_IP_LIMIT = 20;
const EXPORT_IP_WINDOW_SECONDS = 15 * 60;
const EXPORT_JOB_LEASE_SECONDS = 5 * 60;
const EXPORT_MAX_ATTEMPTS = 5;

function parseReactions(raw: string | null): Record<string, string> {
  if (!raw) return {};
  try {
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed)
      ? (parsed as Record<string, string>)
      : {};
  } catch {
    return {};
  }
}

function serializeExportMessage(
  row: ExportMessageRow,
  mediaItems: ExportMediaItem[],
): Record<string, unknown> {
  return {
    message_id: row.id,
    chat_id: row.chat_id,
    sender_user_id: row.sender_user_id,
    sender_profile_id: row.sender_profile_id,
    type: row.type,
    created_at: row.created_at,
    expires_at: row.expires_at,
    reply_to_message_id: row.reply_to_id,
    ciphertext: row.ciphertext,
    nonce: row.nonce,
    auth_tag: row.auth_tag,
    epoch: row.key_epoch,
    is_forwarded: row.is_forwarded === 1,
    is_pinned: row.is_pinned === 1,
    reactions: parseReactions(row.reactions_json),
    media_items: mediaItems,
  };
}

function extractMediaKeyFromUrl(rawUrl: string | null): string | null {
  if (!rawUrl) return null;
  if (rawUrl.startsWith('avatars/') || rawUrl.startsWith('banners/') || rawUrl.startsWith('flicks/')) {
    return rawUrl;
  }
  const match = rawUrl.match(/(?:avatars|banners|flicks)\/[^?#]+/);
  return match ? match[0] : null;
}

export class DataExportService {
  constructor(
    private readonly repo: DataExportRepository,
    private readonly mediaStorage: StoragePort,
    private readonly exportStorage: StoragePort,
    private readonly mail: MailPort,
    private readonly presign: PresignPort,
    private readonly config: AppConfig,
    private readonly clock: Clock,
  ) {}

  async createExportJob(
    userId: string,
    profileId: string,
    options?: { resetJobId?: string | null },
  ): Promise<ExportJobPublicDto> {
    const active = await this.repo.findActiveJobForUser(userId);
    if (active) {
      throw new AppError('EXPORT_ALREADY_RUNNING', 'An export job is already running', 409, {
        legacyBody: {
          code: 'EXPORT_ALREADY_RUNNING',
          error: 'An export job is already running',
          jobId: active.id,
        },
      });
    }

    const hasVault = await this.repo.hasVault(userId);
    if (!hasVault) {
      throw new AppError(
        'VAULT_REQUIRED',
        'Initialize your E2EE Key Vault before requesting an export',
        400,
        {
          legacyBody: {
            code: 'VAULT_REQUIRED',
            error: 'Initialize your E2EE Key Vault before requesting an export',
          },
        },
      );
    }

    const nowSec = this.clock.nowSeconds();
    const job: ExportJobRecord = {
      id: generateId(),
      userId,
      profileId,
      resetJobId: options?.resetJobId ?? null,
      status: 'queued',
      snapshotAt: nowSec,
      requestedAt: nowSec,
      cursorJson: null,
      r2ObjectKey: null,
      multipartUploadId: null,
      sizeBytes: 0,
      emailSentAt: null,
      gateExpiresAt: null,
      r2PurgeAt: nowSec + EXPORT_MIN_R2_RETENTION_SECONDS,
      gateTokenHash: null,
      failedGateAttempts: 0,
      gateLockedUntil: null,
      lockedUntil: null,
      attemptCount: 0,
      lastError: null,
      createdAt: nowSec,
      updatedAt: nowSec,
    };
    await this.repo.insertJob(job);
    return toExportJobPublicDto(job);
  }

  async getCurrentExport(userId: string): Promise<ExportJobPublicDto | null> {
    const job = await this.repo.findLatestJobForUser(userId);
    return job ? toExportJobPublicDto(job) : null;
  }

  async buildExportJob(jobId: string): Promise<ExportJobRecord> {
    const job = await this.repo.findJobById(jobId);
    if (!job) {
      throw new AppError('EXPORT_NOT_FOUND', 'Export job not found', 404);
    }
    return this.executeBuildForJob(job, ZIP_PART_SIZE_BYTES);
  }

  async processNextQueuedJob(partSize = ZIP_PART_SIZE_BYTES): Promise<boolean> {
    const nowSec = this.clock.nowSeconds();
    const job = await this.repo.claimNextQueuedOrStaleJob(nowSec, nowSec + EXPORT_JOB_LEASE_SECONDS);
    if (!job) return false;
    await this.executeBuildForJob(job, partSize);
    return true;
  }

  private async abortAndCleanScratch(
    objectKey: string,
    multipartUploadId: string | null,
    cdScratchKey: string,
    tailScratchKey: string,
  ): Promise<void> {
    if (multipartUploadId && this.exportStorage.resumeMultipartUpload) {
      await this.exportStorage
        .resumeMultipartUpload(objectKey, multipartUploadId)
        .abort()
        .catch(() => {});
    }
    await this.exportStorage.delete(cdScratchKey).catch(() => {});
    await this.exportStorage.delete(tailScratchKey).catch(() => {});
  }

  private async executeBuildForJob(
    job: ExportJobRecord,
    partSize: number,
  ): Promise<ExportJobRecord> {
    const objectKey = `exports/${job.profileId}/${job.id}.zip`;
    const cdScratchKey = `exports/_tmp/${job.id}.cd.json`;
    const tailScratchKey = `exports/_tmp/${job.id}.tail.bin`;
    const filename = formatExportFilename(job.profileId, job.snapshotAt);
    const contentDisposition = `attachment; filename="${filename}"`;

    let savedCheckpoint: ZipCheckpointState | null = null;
    if (job.multipartUploadId) {
      const cdObj = await this.exportStorage.get(cdScratchKey);
      if (cdObj) {
        try {
          savedCheckpoint = JSON.parse(
            new TextDecoder().decode(await cdObj.arrayBuffer()),
          ) as ZipCheckpointState;
        } catch {
          savedCheckpoint = null;
        }
      }
    }

    const writer = new ResumableR2ZipWriter(
      this.exportStorage,
      objectKey,
      contentDisposition,
      cdScratchKey,
      tailScratchKey,
      savedCheckpoint,
      partSize,
    );

    try {
      if (savedCheckpoint) {
        await writer.hydrateTail();
      }

      const vault = await this.repo.getVaultSnapshot(job.userId);
      if (!vault) {
        throw new Error('VAULT_REQUIRED');
      }
      const wrappedKeys = await this.repo.listWrappedKeysSnapshot(job.userId, job.snapshotAt);
      const profile = await this.repo.getProfileSnapshot(job.profileId);
      if (!profile) {
        throw new Error('PROFILE_NOT_FOUND');
      }
      const [followers, following, closeFriends, flicks, chats] = await Promise.all([
        this.repo.listFollowers(job.profileId),
        this.repo.listFollowing(job.profileId),
        this.repo.listCloseFriends(job.profileId),
        this.repo.listFlicksSnapshot(job.profileId, job.snapshotAt),
        this.repo.listChatsForProfile(job.profileId, job.userId, job.snapshotAt),
      ]);

      let mediaIncluded = 0;
      let mediaExpired = 0;
      let totalMessages = 0;

      await writer.addJsonFile('key_blob.json', {
        user_id: vault.userId,
        version: vault.version,
        encrypted_mk: vault.encryptedMk,
        salt: vault.salt,
        kdf_algo: vault.kdfAlgo,
        kdf_params: parseKdfParams(vault.kdfParamsJson),
        cipher_algo: vault.cipherAlgo,
        created_at: vault.createdAt,
        updated_at: vault.updatedAt,
      });

      const chatKeyEpochs = wrappedKeys.filter((k) => k.scopeType === 'chat_epoch');
      const flickKeys = wrappedKeys.filter((k) => k.scopeType === 'flick');
      const privateFeedKeys = wrappedKeys.filter((k) => k.scopeType === 'private_feed');
      const mediaKeys = wrappedKeys.filter((k) => k.scopeType === 'media');
      await writer.addJsonFile(`${job.profileId}/keys/wrapped_keys.json`, {
        chat_key_epochs: chatKeyEpochs,
        flick_keys: flickKeys,
        private_feed_keys: privateFeedKeys,
        media_keys: mediaKeys,
      });

      const copyProfileAsset = async (
        rawUrl: string | null,
        label: string,
      ): Promise<{ media_id: string; media_ref: string; media_expired: boolean } | null> => {
        if (!rawUrl) return null;
        const r2Key = extractMediaKeyFromUrl(rawUrl);
        const mediaId = r2Key ? r2Key.split('/').pop() || label : label;
        const mediaRef = `media/${mediaId}`;
        if (!r2Key) {
          mediaExpired += 1;
          return { media_id: mediaId, media_ref: mediaRef, media_expired: true };
        }
        const obj = await this.mediaStorage.get(r2Key);
        if (!obj) {
          mediaExpired += 1;
          return { media_id: mediaId, media_ref: mediaRef, media_expired: true };
        }
        if (obj.body) {
          await writer.addStreamFile(`${job.profileId}/profile/media/${mediaId}`, obj.body);
        } else {
          await writer.addFile(
            `${job.profileId}/profile/media/${mediaId}`,
            new Uint8Array(await obj.arrayBuffer()),
          );
        }
        mediaIncluded += 1;
        return { media_id: mediaId, media_ref: mediaRef, media_expired: false };
      };

      const avatarInfo = await copyProfileAsset(profile.avatarUrl, 'avatar');
      const bannerInfo = await copyProfileAsset(profile.bannerUrl, 'banner');

      await writer.addJsonFile(`${job.profileId}/profile/profile_info.json`, {
        profile_id: profile.id,
        username: profile.username,
        display_name: profile.displayName,
        bio: profile.bioText,
        joined_at: profile.joinedAt,
        avatar: avatarInfo,
        banner: bannerInfo,
        counts: {
          followers: followers.length,
          following: following.length,
          close_friends: closeFriends.length,
          posts: profile.postsCount,
        },
      });
      await writer.addJsonFile(`${job.profileId}/profile/followers.json`, followers);
      await writer.addJsonFile(`${job.profileId}/profile/following.json`, following);
      await writer.addJsonFile(`${job.profileId}/profile/close_friends.json`, closeFriends);

      const flickReactions = await this.repo.listFlickReactions(flicks.map((f) => f.id));
      const reactionsByFlick = new Map<string, typeof flickReactions>();
      for (const r of flickReactions) {
        const list = reactionsByFlick.get(r.flick_id);
        if (list) list.push(r);
        else reactionsByFlick.set(r.flick_id, [r]);
      }

      for (const flick of flicks) {
        const flickR2Key = `flicks/${flick.profileId}/${flick.id}`;
        const flickObj = await this.mediaStorage.get(flickR2Key);
        let expired = false;
        let mimeType = 'image/jpeg';
        if (!flickObj) {
          expired = true;
          mediaExpired += 1;
        } else {
          mimeType = flickObj.httpMetadata?.contentType || 'image/jpeg';
          if (flickObj.body) {
            await writer.addStreamFile(`${job.profileId}/flicks/media/${flick.id}`, flickObj.body);
          } else {
            await writer.addFile(
              `${job.profileId}/flicks/media/${flick.id}`,
              new Uint8Array(await flickObj.arrayBuffer()),
            );
          }
          mediaIncluded += 1;
        }

        const reactions = (reactionsByFlick.get(flick.id) ?? []).map((r) => ({
          user_id: r.user_id,
          profile_id: r.profile_id,
          username: r.username,
          display_name: r.display_name,
          reaction: r.reaction,
        }));

        await writer.addJsonFile(`${job.profileId}/flicks/${flick.id}.json`, {
          flick_id: flick.id,
          author_profile_id: flick.profileId,
          created_at: flick.createdAt,
          encrypted_caption: {
            ciphertext: flick.captionCiphertext,
            nonce: flick.captionNonce,
            auth_tag: flick.captionAuthTag,
            legacy_caption: flick.caption,
          },
          key_ref: {
            scope: flick.scope,
            epoch: flick.keyEpoch,
            encryption_version: flick.encryptionVersion,
            media_nonce: flick.mediaNonce,
            media_auth_tag: flick.mediaAuthTag,
          },
          media: {
            media_id: flick.id,
            media_ref: `media/${flick.id}`,
            mime_type: mimeType,
            media_expired: expired,
          },
          reactions,
        });
      }

      const participantIds = chats.flatMap((c) => [c.profileAId, c.profileBId]);
      const participantsMap = await this.repo.listChatParticipants(participantIds);
      const chatIndexEntries: Array<Record<string, unknown>> = [];

      for (const chat of chats) {
        const mediaRows = await this.repo.listChatMedia(chat.id, job.snapshotAt);
        const expiredLookup = new Map<string, boolean>();
        for (const mediaRow of mediaRows) {
          const mediaObj = await this.mediaStorage.get(mediaRow.r2_key);
          if (!mediaObj) {
            expiredLookup.set(mediaRow.id, true);
            mediaExpired += 1;
          } else {
            expiredLookup.set(mediaRow.id, false);
            if (mediaObj.body) {
              await writer.addStreamFile(
                `${job.profileId}/chats/${chat.id}/media/${mediaRow.id}`,
                mediaObj.body,
              );
            } else {
              await writer.addFile(
                `${job.profileId}/chats/${chat.id}/media/${mediaRow.id}`,
                new Uint8Array(await mediaObj.arrayBuffer()),
              );
            }
            mediaIncluded += 1;
          }
        }

        const msgCount = await this.repo.countChatMessages(chat.id, job.snapshotAt);
        let pageNum = 0;
        let cursorCreatedAt: number | undefined;
        let cursorId: string | undefined;

        for (;;) {
          const page = await this.repo.listChatMessagesPage({
            chatId: chat.id,
            snapshotAt: job.snapshotAt,
            cursorCreatedAt,
            cursorId,
            limit: EXPORT_MESSAGE_PAGE_SIZE,
          });
          if (page.length === 0) break;
          pageNum += 1;
          totalMessages += page.length;

          const serialized = page.map((msg) => {
            const expanded = extractMediaItemsFromPayload(msg.ciphertext, expiredLookup);
            return serializeExportMessage(msg, expanded);
          });
          await writer.addJsonFile(
            `${job.profileId}/chats/${chat.id}/messages-${pageNum}.json`,
            serialized,
          );

          const last = page[page.length - 1]!;
          cursorCreatedAt = last.created_at;
          cursorId = last.id;
          if (page.length < EXPORT_MESSAGE_PAGE_SIZE) break;
        }

        const pinned = await this.repo.findPinnedMessage(chat.id, job.snapshotAt);
        await writer.addJsonFile(
          `${job.profileId}/chats/${chat.id}/pinned_message.json`,
          pinned
            ? serializeExportMessage(
                pinned,
                extractMediaItemsFromPayload(pinned.ciphertext, expiredLookup),
              )
            : null,
        );

        const participants = [chat.profileAId, chat.profileBId]
          .map((pid) => participantsMap.get(pid))
          .filter((p): p is NonNullable<typeof p> => Boolean(p));

        chatIndexEntries.push({
          chat_id: chat.id,
          type: 'direct',
          status: chat.isBlocked === 1 ? 'blocked' : 'active',
          is_blocked: chat.isBlocked === 1,
          blocked_by_me: chat.blockedByMe === 1,
          participants,
          message_count: msgCount,
          page_count: pageNum,
          last_message_at: chat.lastMessageAt,
          has_pinned_message: pinned != null,
        });

        await this.repo.updateJobProgress({
          jobId: job.id,
          cursorJson: JSON.stringify({ lastChatId: chat.id, mediaIncluded, mediaExpired }),
          multipartUploadId: writer.uploadId,
          lockedUntil: this.clock.nowSeconds() + EXPORT_JOB_LEASE_SECONDS,
          updatedAt: this.clock.nowSeconds(),
        });
      }

      await writer.addJsonFile(`${job.profileId}/chats/index.json`, { chats: chatIndexEntries });

      await writer.addJsonFile('manifest.json', {
        schema_version: 1,
        export_job_id: job.id,
        user_id: job.userId,
        profile_id: job.profileId,
        snapshot_at: job.snapshotAt,
        created_by_app_version: '1.0.7-beta.1',
        crypto: {
          kdf_algo: vault.kdfAlgo,
          kdf_params: parseKdfParams(vault.kdfParamsJson),
          salt: vault.salt,
          cipher_algo: vault.cipherAlgo,
        },
        counts: {
          chats: chats.length,
          messages: totalMessages,
          flicks: flicks.length,
          followers: followers.length,
          following: following.length,
          close_friends: closeFriends.length,
          media_included: mediaIncluded,
          media_expired: mediaExpired,
        },
      });

      const { sizeBytes } = await writer.finish();
      const readyAt = this.clock.nowSeconds();
      const initialPurgeAt = Math.max(
        job.requestedAt + EXPORT_MIN_R2_RETENTION_SECONDS,
        readyAt + EXPORT_GATE_TTL_SECONDS,
      );
      await this.repo.markJobReady({
        jobId: job.id,
        r2ObjectKey: objectKey,
        sizeBytes,
        r2PurgeAt: initialPurgeAt,
        updatedAt: readyAt,
      });

      await this.sendGateEmail(job, readyAt);
      const updated = await this.repo.findJobById(job.id);
      return updated!;
    } catch (error) {
      const nowSec = this.clock.nowSeconds();
      const message = error instanceof Error ? error.message : 'Export build failed';
      const terminal = job.attemptCount >= EXPORT_MAX_ATTEMPTS || message === 'VAULT_REQUIRED';
      if (terminal) {
        await this.abortAndCleanScratch(objectKey, writer.uploadId, cdScratchKey, tailScratchKey);
      } else {
        await writer.checkpoint().catch(() => {});
      }
      await this.repo.markJobFailed({
        jobId: job.id,
        lastError: message,
        status: terminal ? 'failed' : 'queued',
        attemptCount: job.attemptCount,
        r2PurgeAt: nowSec + EXPORT_GATE_TTL_SECONDS,
        updatedAt: nowSec,
      });
      throw error;
    }
  }

  private async sendGateEmail(job: ExportJobRecord, nowSec: number): Promise<void> {
    const auth = await this.repo.getUserAuthRow(job.userId);
    const recipient =
      (auth?.email && auth.email.trim()) ||
      (auth?.recoveryEmailVerified === 1 ? auth.recoveryEmail?.trim() : null) ||
      null;
    if (!recipient) return;

    const rawToken = generateRandomToken(32);
    const tokenHash = await sha256Hex(rawToken);
    const baseUrl = (this.config.exportGateBaseUrl || this.config.corsOrigin).replace(/\/+$/, '');
    const gateLink = `${baseUrl}/download-export?token=${encodeURIComponent(rawToken)}`;
    const emailSentAt = nowSec;
    const gateExpiresAt = emailSentAt + EXPORT_GATE_TTL_SECONDS;
    const r2PurgeAt = Math.max(
      job.requestedAt + EXPORT_MIN_R2_RETENTION_SECONDS,
      emailSentAt + EXPORT_GATE_TTL_SECONDS,
    );

    const mailRes = await this.mail.send({
      to: recipient,
      subject: 'Your Flexiyo data export is ready',
      html: `<p>Your encrypted Flexiyo archive is ready to download.</p><p><a href="${gateLink}">Open secure download page</a></p><p>You will need your Flexiyo account password to unlock the download. This link expires in 24 hours.</p>`,
      text: `Your encrypted Flexiyo archive is ready. Open ${gateLink} and enter your account password to download. This link expires in 24 hours.`,
    });

    if (mailRes.ok) {
      await this.repo.markJobEmailed({
        jobId: job.id,
        gateTokenHash: tokenHash,
        emailSentAt,
        gateExpiresAt,
        r2PurgeAt,
        updatedAt: emailSentAt,
      });
    }
  }

  async unlockExportGate(params: {
    token: string;
    password: string;
    clientIp: string;
  }): Promise<{ downloadUrl: string; expiresAt: number; sizeBytes: number; filename: string }> {
    const nowSec = this.clock.nowSeconds();
    const ipHash = await sha256Hex(params.clientIp || 'unknown');
    const ipAllowed = await this.repo.consumeIpRateLimit({
      rateKey: `gate_ip:${ipHash}`,
      limit: EXPORT_IP_LIMIT,
      windowSec: EXPORT_IP_WINDOW_SECONDS,
      nowSec,
    });
    if (!ipAllowed) {
      throw new AppError('RATE_LIMITED', 'Too many requests, try again later', 429, {
        legacyBody: { code: 'RATE_LIMITED', error: 'Too many requests, try again later' },
      });
    }

    const tokenHash = await sha256Hex(params.token);
    const job = await this.repo.findJobByGateTokenHash(tokenHash);
    if (!job || !job.gateTokenHash || !timingSafeEqualString(tokenHash, job.gateTokenHash)) {
      throw new AppError('GATE_INVALID', 'Invalid or expired download link', 403, {
        legacyBody: { code: 'GATE_INVALID', error: 'Invalid or expired download link' },
      });
    }

    if (job.status !== 'emailed' || !job.gateExpiresAt || nowSec > job.gateExpiresAt) {
      throw new AppError('GATE_EXPIRED', 'Download link has expired', 410, {
        legacyBody: { code: 'GATE_EXPIRED', error: 'Download link has expired' },
      });
    }

    if (job.gateLockedUntil != null && nowSec < job.gateLockedUntil) {
      throw new AppError('GATE_LOCKED', 'Too many failed attempts. Try again later.', 429, {
        legacyBody: {
          code: 'GATE_LOCKED',
          error: 'Too many failed attempts. Try again later.',
          lockedUntil: job.gateLockedUntil,
        },
      });
    }

    const user = await this.repo.getUserAuthRow(job.userId);
    const validPassword = user ? await verifyPassword(params.password, user.passwordHash) : false;
    if (!validPassword) {
      await this.repo.recordGateFailure(
        job.id,
        EXPORT_GATE_MAX_FAILED_ATTEMPTS,
        nowSec + EXPORT_GATE_LOCK_SECONDS,
        nowSec,
      );
      throw new AppError('INVALID_CREDENTIALS', 'Invalid account password', 401, {
        legacyBody: { code: 'INVALID_CREDENTIALS', error: 'Invalid account password' },
      });
    }

    await this.repo.resetGateFailures(job.id, nowSec);

    if (!job.r2ObjectKey) {
      throw new AppError('EXPORT_NOT_AVAILABLE', 'Export archive is unavailable', 404, {
        legacyBody: { code: 'EXPORT_NOT_AVAILABLE', error: 'Export archive is unavailable' },
      });
    }

    const head = await this.exportStorage.head(job.r2ObjectKey);
    if (!head) {
      throw new AppError('EXPORT_NOT_AVAILABLE', 'Export archive is unavailable', 404, {
        legacyBody: { code: 'EXPORT_NOT_AVAILABLE', error: 'Export archive is unavailable' },
      });
    }

    const filename = formatExportFilename(job.profileId, job.snapshotAt);
    const signed = await this.presign.signGetUrl({
      key: job.r2ObjectKey,
      expiresInSeconds: EXPORT_PRESIGN_TTL_SECONDS,
      filename,
    });

    return {
      downloadUrl: signed.url,
      expiresAt: signed.expiresAt,
      sizeBytes: head.size,
      filename,
    };
  }

  async cleanupExpiredExports(limit = 50): Promise<number> {
    const nowSec = this.clock.nowSeconds();
    const jobs = await this.repo.listExpiredForCleanup(nowSec, limit);
    let cleaned = 0;

    for (const job of jobs) {
      const objectKey = job.r2ObjectKey || `exports/${job.profileId}/${job.id}.zip`;
      const cdScratchKey = `exports/_tmp/${job.id}.cd.json`;
      const tailScratchKey = `exports/_tmp/${job.id}.tail.bin`;

      await this.abortAndCleanScratch(
        objectKey,
        job.multipartUploadId,
        cdScratchKey,
        tailScratchKey,
      );
      await this.exportStorage.delete(objectKey).catch(() => {});
      await this.repo.markJobExpired(job.id, nowSec);
      cleaned += 1;
    }
    return cleaned;
  }
}
