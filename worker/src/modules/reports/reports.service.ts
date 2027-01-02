import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import { parseMessageContent } from '../../core/message-content.js';
import type { CreateReportInput } from './reports.dto.js';
import type { ReportsRepository } from './reports.repository.interface.js';
import type { ReporterReportItem, ReportTimelineEvent } from './reports.types.js';

const MAX_REPORTS_PER_HOUR = 15;
const RATE_WINDOW_SEC = 3600;
const DEFAULT_LIST_LIMIT = 50;
const MAX_LIST_LIMIT = 100;

function formatTargetLabel(
  type: ReporterReportItem['type'],
  targetUsername: string | null,
  targetName: string | null,
): string {
  const handle = targetUsername ? `@${targetUsername}` : null;
  if (type === 'profile') {
    if (targetName && handle) return `${targetName} (${handle})`;
    return handle ?? 'Profile';
  }
  if (type === 'flick') return handle ? `Flick by ${handle}` : 'Flick';
  if (type === 'chat') return handle ? `Chat with ${handle}` : 'Chat';
  return handle ? `Message from ${handle}` : 'Message';
}

function buildTimeline(
  status: string,
  createdAt: number,
  updatedAt: number,
  resolvedAt: number | null,
): ReportTimelineEvent[] {
  const events: ReportTimelineEvent[] = [{ status: 'pending', at: createdAt }];
  if (status === 'reviewing') {
    events.push({ status: 'reviewing', at: updatedAt });
  } else if (status === 'resolved' || status === 'dismissed') {
    events.push({ status, at: resolvedAt ?? updatedAt });
  }
  return events;
}

export class ReportsService {
  constructor(
    private readonly repo: ReportsRepository,
    private readonly clock: Clock,
    private readonly adminPublicKey?: string,
    private readonly media?: R2Bucket,
  ) {}

  async submitReport(
    reporterUserId: string,
    reporterProfileId: string,
    input: CreateReportInput,
    reporterSessionId: number | null = null,
  ): Promise<{ reportId: string; status: 'pending' }> {
    const nowSec = this.clock.nowSeconds();
    const recentCount = await this.repo.countRecentByReporter(
      reporterProfileId,
      nowSec - RATE_WINDOW_SEC,
    );
    if (recentCount >= MAX_REPORTS_PER_HOUR) {
      throw new AppError(
        'RATE_LIMITED',
        'Too many reports submitted recently. Please try again later.',
        429,
      );
    }

    const id = crypto.randomUUID();
    const details = input.details?.trim() || null;
    let reportedProfileId: string | null = null;
    let payload: Record<string, unknown>;

    if (input.type === 'message') {
      const messageId = input.contentId;
      const target = await this.repo.findMessageTarget(messageId, reporterProfileId);
      if (!target) {
        throw new AppError('NOT_FOUND', 'Reported message was not found', 404);
      }
      if (target.ownerUserId === reporterUserId) {
        throw new AppError('INVALID_TARGET', 'You cannot report your own content', 400);
      }
      reportedProfileId = target.ownerProfileId;
      await this.repo.holdMessage(messageId, target.chatId, false);
      const anchor = await this.repo.findMessageReportRow(messageId, target.chatId);
      const context = anchor
        ? await this.repo.listMessageContext(target.chatId, anchor.createdAt, anchor.id)
        : { previousCursor: [], nextCursor: [] };
      const versions = anchor ? {
        v0: parseMessageContent(anchor.v0Content),
        v1: parseMessageContent(anchor.v1Content),
        v2: parseMessageContent(anchor.v2Content),
      } : null;
      payload = {
        id,
        type: 'message',
        reason: input.reason,
        details,
        metadata: {
          messageId,
          chatId: target.chatId,
          content: versions,
        },
        context: { messages: context },
      };
    } else if (input.type === 'chat') {
      const chatId = input.contentId;
      const chat = await this.repo.findChatTarget(chatId, reporterProfileId);
      if (!chat) {
        throw new AppError('NOT_FOUND', 'Reported chat was not found', 404);
      }
      reportedProfileId = chat.otherProfileId;
      const messages = await this.repo.listChatContext(chatId);
      payload = {
        id,
        type: 'chat',
        reason: input.reason,
        details,
        metadata: { chatId },
        context: { messages: { previousCursor: [], nextCursor: messages } },
      };
    } else if (input.type === 'profile') {
      const profileId = input.contentId;
      const profile = await this.repo.findProfile(profileId);
      if (!profile) {
        throw new AppError('NOT_FOUND', 'Reported profile was not found', 404);
      }
      if (profile.id === reporterProfileId) {
        throw new AppError('INVALID_TARGET', 'You cannot report your own content', 400);
      }
      reportedProfileId = profile.id;
      payload = {
        id,
        type: 'profile',
        reason: input.reason,
        details,
        metadata: {
          profileId: profile.id,
          username: profile.username,
          name: profile.name,
        },
        context: {},
      };
    } else {
      const flickId = input.contentId;
      const flick = await this.repo.findFlick(flickId);
      if (!flick) {
        throw new AppError('NOT_FOUND', 'Reported flick was not found', 404);
      }
      if (flick.profileId === reporterProfileId) {
        throw new AppError('INVALID_TARGET', 'You cannot report your own content', 400);
      }
      reportedProfileId = flick.profileId;
      const r2ObjectId = await this.encryptFlickMedia(flick.flickUrl, id);
      payload = {
        id,
        type: 'flick',
        reason: input.reason,
        details,
        metadata: {
          flickId,
          caption: null,
          r2ObjectId,
        },
        context: {},
      };
    }

    const plaintext = JSON.stringify(payload);
    const content = await this.encryptForAdmin(plaintext);
    await this.repo.createReport({
      id,
      reporterProfileId,
      reportedProfileId,
      reporterSessionId,
      type: input.type,
      reason: input.reason,
      details,
      content,
      createdAt: nowSec,
    });

    return {
      reportId: id,
      status: 'pending',
    };
  }

  async listReportsForReporter(
    reporterProfileId: string,
    cursor?: string | null,
    limit = DEFAULT_LIST_LIMIT,
  ): Promise<{ reports: ReporterReportItem[]; nextCursor: string | null }> {
    const safeLimit = Math.min(Math.max(1, limit), MAX_LIST_LIMIT);
    let beforeCreatedAt: number | null = null;
    let beforeId: string | null = null;

    if (cursor) {
      const sep = cursor.indexOf(':');
      if (sep > 0) {
        const parsedTs = Number.parseInt(cursor.slice(0, sep), 10);
        const parsedId = cursor.slice(sep + 1);
        if (Number.isFinite(parsedTs) && parsedId.length > 0) {
          beforeCreatedAt = parsedTs;
          beforeId = parsedId;
        }
      }
    }

    const rows = await this.repo.listByReporter(
      reporterProfileId,
      safeLimit + 1,
      beforeCreatedAt,
      beforeId,
    );
    const hasMore = rows.length > safeLimit;
    const page = hasMore ? rows.slice(0, safeLimit) : rows;

    const reports: ReporterReportItem[] = page.map((row) => {
      const isResolved = row.status === 'resolved' || row.status === 'dismissed';
      const item: ReporterReportItem = {
        id: row.id,
        type: row.type,
        reason: row.reason ?? 'other',
        status: row.status,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        targetLabel: formatTargetLabel(row.type, row.targetUsername, row.targetName),
        timeline: buildTimeline(row.status, row.createdAt, row.updatedAt, row.resolvedAt),
      };
      if (isResolved && row.resolutionNote) {
        item.resolvedNote = row.resolutionNote;
      }
      return item;
    });

    const last = page.at(-1);
    return {
      reports,
      nextCursor: hasMore && last ? `${last.createdAt}:${last.id}` : null,
    };
  }

  private async encryptForAdmin(plaintext: string): Promise<string> {
    if (!this.adminPublicKey) {
      throw new AppError('ADMIN_KEY_UNAVAILABLE', 'Admin report encryption is unavailable', 503);
    }
    const pem = this.adminPublicKey
      .replace(/-----[^-]+-----/g, '')
      .replace(/\s/g, '');
    const der = Uint8Array.from(atob(pem), (char) => char.charCodeAt(0));
    const key = await crypto.subtle.importKey(
      'spki',
      der,
      { name: 'RSA-OAEP', hash: 'SHA-256' },
      false,
      ['encrypt'],
    );
    // Hybrid AES-GCM + RSA-OAEP so payloads >190 bytes encrypt cleanly.
    const aesKey = crypto.getRandomValues(new Uint8Array(32));
    const nonce = crypto.getRandomValues(new Uint8Array(12));
    const aesCryptoKey = await crypto.subtle.importKey(
      'raw',
      aesKey,
      { name: 'AES-GCM' },
      false,
      ['encrypt'],
    );
    const ciphertext = new Uint8Array(await crypto.subtle.encrypt(
      { name: 'AES-GCM', iv: nonce },
      aesCryptoKey,
      new TextEncoder().encode(plaintext),
    ));
    const sealedKey = new Uint8Array(await crypto.subtle.encrypt(
      { name: 'RSA-OAEP' },
      key,
      aesKey,
    ));
    aesKey.fill(0);
    return JSON.stringify({
      v: 1,
      nonce: btoa(String.fromCharCode(...nonce)),
      key: btoa(String.fromCharCode(...sealedKey)),
      ciphertext: btoa(String.fromCharCode(...ciphertext)),
    });
  }

  private async encryptFlickMedia(sourceKey: string, reportId: string): Promise<string> {
    if (!this.media) {
      throw new AppError('MEDIA_STORAGE_UNAVAILABLE', 'Media storage is unavailable', 503);
    }
    if (!this.adminPublicKey) {
      throw new AppError('ADMIN_KEY_UNAVAILABLE', 'Admin report encryption is unavailable', 503);
    }
    const source = await this.media.get(sourceKey);
    if (!source) {
      throw new AppError('NOT_FOUND', 'Reported flick media was not found', 404);
    }
    const raw = new Uint8Array(await source.arrayBuffer());
    const aesKey = crypto.getRandomValues(new Uint8Array(32));
    const nonce = crypto.getRandomValues(new Uint8Array(12));
    const aesCryptoKey = await crypto.subtle.importKey(
      'raw',
      aesKey,
      { name: 'AES-GCM' },
      false,
      ['encrypt'],
    );
    const sealed = new Uint8Array(await crypto.subtle.encrypt(
      { name: 'AES-GCM', iv: nonce },
      aesCryptoKey,
      raw,
    ));
    const pem = this.adminPublicKey
      .replace(/-----[^-]+-----/g, '')
      .replace(/\s/g, '');
    const rsaKey = await crypto.subtle.importKey(
      'spki',
      Uint8Array.from(atob(pem), (char) => char.charCodeAt(0)),
      { name: 'RSA-OAEP', hash: 'SHA-256' },
      false,
      ['encrypt'],
    );
    const sealedKey = new Uint8Array(await crypto.subtle.encrypt(
      { name: 'RSA-OAEP' },
      rsaKey,
      aesKey,
    ));
    const r2ObjectId = `ugc-reports/${reportId}/${sourceKey}`;
    await this.media.put(r2ObjectId, JSON.stringify({
      nonce: btoa(String.fromCharCode(...nonce)),
      key: btoa(String.fromCharCode(...sealedKey)),
      ciphertext: btoa(String.fromCharCode(...sealed)),
    }), {
      httpMetadata: { contentType: 'application/octet-stream' },
    });
    raw.fill(0);
    aesKey.fill(0);
    nonce.fill(0);
    return r2ObjectId;
  }
}
