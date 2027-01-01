import { AppError } from '../../core/app-error.js';
import { uuidToBase62 } from '../../core/base62.js';
import type { Clock } from '../../core/clock.js';
import type { AppConfig } from '../../core/config.js';
import { generateId } from '../../ports/crypto.port.js';
import type { PushNotification, PushPort } from '../../ports/push.port.js';
import type {
  RegisterPushTokenInput,
  SendMessagePushInput,
  SendRequestPushInput,
  UnregisterPushTokenInput,
} from './push.dto.js';
import type { PushRepository } from './push.repository.interface.js';
import { MAX_PUSH_TOKENS_PER_USER } from './push.types.js';

export class PushService {
  constructor(
    private readonly pushRepo: PushRepository,
    private readonly pushPort: PushPort,
    private readonly config: Pick<AppConfig, 'vapidPublicKey'>,
    private readonly clock: Clock,
  ) {}

  getVapidPublicKey(): string {
    const publicKey = this.config.vapidPublicKey?.trim();
    if (!publicKey) {
      throw new AppError('WEB_PUSH_NOT_CONFIGURED', 'Web push is not configured', 503);
    }
    return publicKey;
  }

  async registerToken(input: RegisterPushTokenInput): Promise<{ ok: true }> {
    const platform = input.platform ?? 'android';
    if (platform === 'web' && !this.pushPort.parseWebPushSubscription(input.token)) {
      throw new AppError('INVALID_WEB_PUSH_SUB', 'Invalid web push subscription payload', 400);
    }

    const ok = await this.pushRepo.registerToken({
      id: generateId(),
      userId: input.userId,
      token: input.token,
      platform,
      sessionId: input.sessionId,
      nowSec: this.clock.nowSeconds(),
      maxTokens: MAX_PUSH_TOKENS_PER_USER,
    });

    if (!ok) {
      throw new AppError(
        'push_token_limit_reached',
        `An account may register at most ${MAX_PUSH_TOKENS_PER_USER} push tokens`,
        409,
        {
          legacyBody: {
            error: 'push_token_limit_reached',
            message: `An account may register at most ${MAX_PUSH_TOKENS_PER_USER} push tokens`,
            limit: MAX_PUSH_TOKENS_PER_USER,
          },
        },
      );
    }

    return { ok: true };
  }

  async unregisterToken(input: UnregisterPushTokenInput): Promise<{ ok: true }> {
    await this.pushRepo.unregisterToken(input.userId, input.token);
    return { ok: true };
  }

  async sendWebPushToToken(token: string, notification: PushNotification): Promise<void> {
    const outcome = await this.pushPort.sendWebPush(token, notification);
    if (outcome === 'pruned') {
      await this.pushRepo.deleteTokenByValue(token);
    }
  }

  async sendWebPushToUser(
    userId: string,
    notification: PushNotification,
    limit?: number,
  ): Promise<void> {
    const tokens = await this.pushRepo.listWebTokensForUser(userId, limit);
    if (tokens.length === 0) return;
    await Promise.allSettled(
      tokens.map((token) => this.sendWebPushToToken(token, notification)),
    );
  }

  async sendPushToUser(userId: string, notification: PushNotification): Promise<void> {
    try {
      const rows = await this.pushRepo.listTokensForUser(userId, MAX_PUSH_TOKENS_PER_USER);
      if (rows.length === 0) {
        console.log(`Push skipped user=${userId}: no registered tokens`);
        return;
      }

      const webRows = rows.filter((r) => r.platform === 'web');
      const mobileTokens = rows.filter((r) => r.platform !== 'web').map((r) => r.token);

      if (webRows.length > 0) {
        await Promise.allSettled(
          webRows.map((row) => this.sendWebPushToToken(row.token, notification)),
        );
      }

      if (mobileTokens.length === 0) return;
      if (!this.pushPort.isFcmConfigured()) return;

      const outcomes = await this.pushPort.sendFcmNotification(mobileTokens, notification);
      let accepted = 0;
      let failed = 0;
      let pruned = 0;
      let authError = 0;

      for (let i = 0; i < mobileTokens.length; i += 1) {
        const token = mobileTokens[i];
        const attempt = outcomes.get(token);
        const label = `device #${i + 1}`;
        if (!attempt) continue;

        switch (attempt.outcome) {
          case 'accepted':
            accepted += 1;
            break;
          case 'pruned':
            await this.pushRepo.deleteTokenByValue(token);
            pruned += 1;
            console.warn(
              `FCM token removed for ${label}: permanently invalid` +
                ` (status ${attempt.status ?? 'n/a'}${attempt.errorCode ? `, ${attempt.errorCode}` : ''})`,
            );
            break;
          case 'auth_error':
            authError += 1;
            console.error(
              `FCM rejected push for ${label}: authorization failed` +
                ` (status ${attempt.status ?? 'n/a'}${attempt.errorCode ? `, ${attempt.errorCode}` : ''})` +
                ' verify FCM_SERVICE_ACCOUNT project and Firebase Messaging permissions',
            );
            break;
          case 'transient':
            failed += 1;
            console.warn(
              `FCM push temporarily failed for ${label}` +
                ` (status ${attempt.status ?? 'n/a'}${attempt.errorCode ? `, ${attempt.errorCode}` : ''})` +
                `${attempt.detail ? `: ${attempt.detail}` : ''}`,
            );
            break;
          default:
            failed += 1;
            console.error(
              `FCM rejected push for ${label}` +
                ` (status ${attempt.status ?? 'n/a'}${attempt.errorCode ? `, ${attempt.errorCode}` : ''})` +
                `${attempt.detail ? `: ${attempt.detail}` : ''}`,
            );
        }
      }

      console.log(
        `FCM push user=${userId} tokens=${mobileTokens.length} accepted=${accepted} failed=${failed} pruned=${pruned} authErrors=${authError}`,
      );
    } catch (error) {
      console.error('push delivery failed', error);
    }
  }

  async sendDataOnlyPushToUser(userId: string, data: Record<string, string>): Promise<void> {
    try {
      const tokens = await this.pushRepo.listMobileTokensForUser(userId, MAX_PUSH_TOKENS_PER_USER);
      if (tokens.length === 0) {
        console.log(`FCM data push skipped user=${userId}: no mobile tokens`);
        return;
      }
      if (!this.pushPort.isFcmConfigured()) {
        console.warn(`FCM data push skipped user=${userId}: FCM not configured`);
        return;
      }

      const outcomes = await this.pushPort.sendFcmData(tokens, data);
      let accepted = 0;
      let failed = 0;
      let pruned = 0;
      let authErrors = 0;
      for (const [token, result] of outcomes) {
        if (result.outcome === 'pruned') {
          pruned += 1;
          await this.pushRepo.deleteTokenByValue(token);
        } else if (result.outcome === 'accepted') {
          accepted += 1;
        } else if (result.outcome === 'auth_error') {
          authErrors += 1;
        } else {
          failed += 1;
        }
      }
      console.log(
        `FCM data push user=${userId} type=${data.type ?? 'unknown'} tokens=${tokens.length} accepted=${accepted} failed=${failed} pruned=${pruned} authErrors=${authErrors}`,
      );
    } catch (error) {
      console.error('Data push dispatch failed', error);
    }
  }

  async sendMessagePush(params: SendMessagePushInput): Promise<void> {
    try {
      const recipientUserId = await this.pushRepo.findProfileUserId(params.recipientProfileId);
      if (!recipientUserId) return;

      const recipient = await this.pushRepo.findPreferences(recipientUserId);
      const receiveMode = recipient?.pushRecieve ?? 'everyone';
      if (receiveMode === 'disabled') return;

      const showContentMode = recipient?.pushShowContent ?? 'everyone';
      let isFollower: boolean | null = null;
      if (receiveMode === 'followers' || showContentMode === 'followers') {
        isFollower = await this.pushRepo.isFollower(
          params.senderProfileId,
          params.recipientProfileId,
        );
      }

      if (receiveMode === 'followers' && !isFollower) return;

      const allowContent =
        showContentMode === 'everyone' ||
        (showContentMode === 'followers' && isFollower === true);

      const sender = await this.pushRepo.findSenderProfile(params.senderProfileId);
      const senderLabel =
        sender?.name && sender.name.trim().length > 0
          ? sender.name.trim()
          : (sender?.username ?? 'New message');

      let imageUrl = params.imageUrl?.trim() || null;
      if (!imageUrl) {
        if (params.isGroup) {
          const group = await this.pushRepo.findGroupSummary(params.chatId);
          imageUrl = group?.avatar_url?.trim() || null;
        } else {
          imageUrl = sender?.avatar_url?.trim() || null;
        }
      }

      const data: Record<string, string> = {
        type: 'chat_message',
        chatId: uuidToBase62(params.chatId),
        senderId: params.senderProfileId,
        senderName: senderLabel,
        showContent: allowContent ? '1' : '0',
        createdAt: String(params.createdAt ?? this.clock.nowSeconds()),
      };
      if (allowContent && imageUrl) data.image = imageUrl;
      if (params.messageId) data.messageId = params.messageId;
      if (params.ciphertext) data.ciphertext = params.ciphertext;
      if (params.nonce) data.nonce = params.nonce;
      if (params.authTag) data.authTag = params.authTag;
      if (params.keyEpoch !== undefined) data.keyEpoch = String(params.keyEpoch);
      if (params.senderDeviceId !== undefined) {
        data.senderDeviceId = String(params.senderDeviceId);
      }

      await this.sendDataOnlyPushToUser(recipientUserId, data);

      await this.sendWebPushToUser(
        recipientUserId,
        {
          title: allowContent ? senderLabel : 'Flexiyo',
          body: allowContent ? 'Sent a message' : 'You have a new message',
          ...(allowContent && imageUrl ? { image: imageUrl } : {}),
          tag: uuidToBase62(params.chatId),
          data,
        },
        MAX_PUSH_TOKENS_PER_USER,
      );
    } catch (error) {
      console.error('Message push dispatch failed', error);
    }
  }

  async sendRequestPush(params: SendRequestPushInput): Promise<void> {
    try {
      const recipientUserId = await this.pushRepo.findProfileUserId(params.receiverProfileId);
      if (!recipientUserId) return;

      const recipient = await this.pushRepo.findPreferences(recipientUserId);
      const receiveMode = recipient?.pushRecieve ?? 'everyone';
      if (receiveMode === 'disabled') return;

      const sender = await this.pushRepo.findSenderProfile(params.senderProfileId);
      const displayName =
        sender?.name && sender.name.trim().length > 0
          ? sender.name.trim()
          : (sender?.username ?? 'Someone');
      const actionVerb = params.requestType === 'follow' ? 'follow' : 'message';

      const imageUrl = sender?.avatar_url?.trim() || undefined;
      await this.sendPushToUser(recipientUserId, {
        title: displayName,
        body: `${displayName} has requested to ${actionVerb} you`,
        ...(imageUrl ? { image: imageUrl } : {}),
        tag: `request:${params.requestId}`,
        data: {
          type: params.requestType === 'follow' ? 'follow_request' : 'message_request',
          requestId: params.requestId,
          senderId: params.senderProfileId,
          actions: JSON.stringify(['Accept', 'Decline']),
        },
      });
    } catch (error) {
      console.error('Request push dispatch failed', error);
    }
  }
}
