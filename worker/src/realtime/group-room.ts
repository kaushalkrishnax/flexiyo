import { FcmWebPushAdapter } from '../adapters/fcm-web-push.adapter.js';
import { resolveIdOrShortId } from '../core/base62.js';
import { SystemClock } from '../core/clock.js';
import { buildConfig } from '../core/config.js';
import { createSqlDatabase, type SqlDatabase } from '../core/db.js';
import { validateChatEnvelope } from '../modules/keys/keys.validation.js';
import { PushService } from '../modules/push/push.service.js';
import { PushTursoRepository } from '../modules/push/push.turso.repository.js';
import { verifyJWT } from '../ports/crypto.port.js';
import type { Env, JWTPayload } from '../types.js';
import { serializeMessageContent } from '../core/message-content.js';

const MAX_FRAME_BYTES = 64 * 1024;
const MAX_GROUP_CALL_PARTICIPANTS = 8;
const SOCKET_OPEN = 1;
const ROOM_META_TTL_MS = 60_000;
const PING_FRAME = '{"type":"ping"}';
const PONG_FRAME = '{"type":"pong"}';

interface GroupSessionState {
  sessionId: string;
  userId: string;
  profileId: string;
  deviceId: number | null;
  groupId: string;
  connectedAt: number;
}

interface MemberPrivacy {
  readReceiptsEnabled: boolean;
  typingIndicatorEnabled: boolean;
}

interface CachedGroupMeta {
  groupId: string;
  keyEpoch: number;
  keyRotationRequired: boolean;
  disappearingTimer: number;
  privacyByProfile: Record<string, MemberPrivacy>;
  cachedAt: number;
}

export class GroupRoom {
  private readonly state: DurableObjectState;
  private readonly env: Env;
  private readonly db: SqlDatabase;
  private readonly pushService: PushService;
  private groupMeta: CachedGroupMeta | null = null;
  private readonly callParticipants = new Map<string, Set<string>>();

  constructor(state: DurableObjectState, env: Env) {
    this.state = state;
    this.env = env;
    this.db = createSqlDatabase(env);
    const config = buildConfig(env);
    this.pushService = new PushService(
      new PushTursoRepository(this.db),
      new FcmWebPushAdapter({
        fcmServiceAccount: config.fcmServiceAccount,
        vapidPublicKey: config.vapidPublicKey,
        vapidPrivateKey: config.vapidPrivateKey,
        vapidSubject: config.vapidSubject,
      }),
      config,
      new SystemClock(),
    );
    state.setWebSocketAutoResponse(new WebSocketRequestResponsePair(PING_FRAME, PONG_FRAME));
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname === '/ws') {
      return this.handleWebSocket(request);
    }
    if (url.pathname === '/broadcast' && request.method === 'POST') {
      return this.handleBroadcast(request);
    }
    return new Response('Not found', { status: 404 });
  }

  private async handleWebSocket(request: Request): Promise<Response> {
    const upgradeHeader = request.headers.get('Upgrade');
    if (!upgradeHeader || upgradeHeader.toLowerCase() !== 'websocket') {
      return new Response('Expected WebSocket upgrade', { status: 426 });
    }
    const url = new URL(request.url);
    const token = url.searchParams.get('ticket');
    const rawGroupId = url.searchParams.get('groupId');
    const groupId = rawGroupId ? (resolveIdOrShortId(rawGroupId) ?? rawGroupId) : null;
    const profileId = url.searchParams.get('profileId');
    const deviceIdRaw = url.searchParams.get('deviceId');

    if (!token || !groupId || !profileId) {
      return new Response(JSON.stringify({ error: 'Missing required parameters' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    let payload: Record<string, unknown> | null = null;
    try {
      payload = await verifyJWT(token, this.env.JWT_SECRET);
    } catch {
      payload = null;
    }
    if (!payload || payload['typ'] !== 'ws_ticket') {
      return new Response(JSON.stringify({ error: 'Invalid or expired ticket' }), { status: 401 });
    }
    const jwtPayload = payload as unknown as JWTPayload;
    const parsedDeviceId = deviceIdRaw ? Number(deviceIdRaw) : null;
    const deviceId =
      parsedDeviceId != null && Number.isInteger(parsedDeviceId) && parsedDeviceId > 0
        ? parsedDeviceId
        : null;

    const member = await this.db
      .prepare(
        `SELECT gm.status FROM group_members gm
         JOIN user_profiles up ON up.id = gm.profile_id
         WHERE gm.group_id = ? AND gm.profile_id = ? AND up.user_id = ? AND gm.status = 'active'
         LIMIT 1`,
      )
      .bind(groupId, profileId, jwtPayload.sub)
      .first<{ status: string }>();
    if (!member) {
      return new Response(JSON.stringify({ error: 'Not a group member' }), { status: 403 });
    }

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair) as [WebSocket, WebSocket];
    const session: GroupSessionState = {
      sessionId: crypto.randomUUID(),
      userId: jwtPayload.sub,
      profileId,
      deviceId,
      groupId,
      connectedAt: Date.now(),
    };
    this.state.acceptWebSocket(server, [jwtPayload.sub, profileId]);
    server.serializeAttachment(session);
    server.send(JSON.stringify({ type: 'connected', groupId, userId: jwtPayload.sub, profileId }));
    return new Response(null, { status: 101, webSocket: client });
  }

  private readMeta(ws: WebSocket): GroupSessionState | null {
    const meta = ws.deserializeAttachment() as Partial<GroupSessionState> | null;
    if (!meta || !meta.userId || !meta.profileId || !meta.groupId || !meta.sessionId) {
      return null;
    }
    return {
      sessionId: meta.sessionId,
      userId: meta.userId,
      profileId: meta.profileId,
      deviceId: typeof meta.deviceId === 'number' ? meta.deviceId : null,
      groupId: meta.groupId,
      connectedAt: typeof meta.connectedAt === 'number' ? meta.connectedAt : 0,
    };
  }

  private sendFrame(ws: WebSocket, frame: string): boolean {
    if (ws.readyState > SOCKET_OPEN) return false;
    try {
      ws.send(frame);
      return true;
    } catch {
      return false;
    }
  }

  private async loadGroupMeta(groupId: string, force = false): Promise<CachedGroupMeta | null> {
    const now = Date.now();
    if (
      !force &&
      this.groupMeta &&
      this.groupMeta.groupId === groupId &&
      now - this.groupMeta.cachedAt < ROOM_META_TTL_MS
    ) {
      return this.groupMeta;
    }
    const [groupRow, stateRes] = await this.db.batch([
      this.db
        .prepare('SELECT key_epoch, key_rotation_required, disappearing_timer FROM groups WHERE id = ? LIMIT 1')
        .bind(groupId),
      this.db
        .prepare(
          `SELECT profile_id, read_receipts_enabled, typing_indicator_enabled
           FROM group_user_state WHERE group_id = ?`,
        )
        .bind(groupId),
    ]);
    const g = groupRow.results?.[0] as
      | { key_epoch: number; key_rotation_required: number; disappearing_timer: number }
      | undefined;
    if (!g) return null;
    const privacyByProfile: Record<string, MemberPrivacy> = {};
    for (const row of (stateRes.results ?? []) as Array<{
      profile_id: string;
      read_receipts_enabled: number;
      typing_indicator_enabled: number;
    }>) {
      privacyByProfile[row.profile_id] = {
        readReceiptsEnabled: row.read_receipts_enabled !== 0,
        typingIndicatorEnabled: row.typing_indicator_enabled !== 0,
      };
    }
    this.groupMeta = {
      groupId,
      keyEpoch: g.key_epoch,
      keyRotationRequired: g.key_rotation_required === 1,
      disappearingTimer: g.disappearing_timer,
      privacyByProfile,
      cachedAt: now,
    };
    return this.groupMeta;
  }

  private async handleBroadcast(request: Request): Promise<Response> {
    let body: { events?: Array<Record<string, unknown>> };
    try {
      body = (await request.json()) as { events?: Array<Record<string, unknown>> };
    } catch {
      return new Response('Invalid JSON', { status: 400 });
    }
    const events = Array.isArray(body.events) ? body.events.slice(0, 100) : [];
    let delivered = 0;
    for (const event of events) {
      const type = event.type;
      if (
        type === 'group_state_updated' ||
        type === 'group_member_joined' ||
        type === 'group_member_left' ||
        type === 'group_key_epoch' ||
        type === 'group_updated'
      ) {
        this.groupMeta = null;
      }
      if (type === 'group_messages_read') {
        const groupId = typeof event.groupId === 'string' ? event.groupId : null;
        const readBy = typeof event.readBy === 'string' ? event.readBy : null;
        const meta = groupId ? await this.loadGroupMeta(groupId) : null;
        if (meta && readBy && meta.privacyByProfile[readBy]?.readReceiptsEnabled === false) {
          continue;
        }
        const frame = JSON.stringify(event);
        for (const ws of this.state.getWebSockets()) {
          const s = this.readMeta(ws);
          if (!s) continue;
          // Symmetric read receipts: recipients with read_receipts_enabled = 0 also do not see others' receipts.
          if (meta && meta.privacyByProfile[s.profileId]?.readReceiptsEnabled === false) continue;
          if (this.sendFrame(ws, frame)) delivered++;
        }
        continue;
      }
      const frame = JSON.stringify(event);
      for (const ws of this.state.getWebSockets()) {
        if (this.sendFrame(ws, frame)) delivered++;
      }
    }
    return Response.json({ delivered });
  }

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    if (typeof message !== 'string') return;
    if (message.length > MAX_FRAME_BYTES) {
      ws.close(1009, 'Frame too large');
      return;
    }
    const session = this.readMeta(ws);
    if (!session) return;

    let msg: Record<string, unknown>;
    try {
      msg = JSON.parse(message) as Record<string, unknown>;
    } catch {
      this.sendFrame(ws, JSON.stringify({ type: 'error', code: 'invalid_json' }));
      return;
    }

    const type = msg.type;
    const requestId = typeof msg.requestId === 'string' ? msg.requestId : undefined;

    if (type === 'ping') {
      this.sendFrame(ws, JSON.stringify({ type: 'pong', requestId }));
      return;
    }

    // Symmetric per-group typing indicator enforcement
    if (type === 'typing_start' || type === 'typing_stop') {
      const meta = await this.loadGroupMeta(session.groupId);
      if (!meta) return;
      if (meta.privacyByProfile[session.profileId]?.typingIndicatorEnabled === false) {
        return;
      }
      const frame = JSON.stringify({ type, groupId: session.groupId, userId: session.profileId });
      for (const peer of this.state.getWebSockets()) {
        const pMeta = this.readMeta(peer);
        if (!pMeta || pMeta.profileId === session.profileId) continue;
        if (meta.privacyByProfile[pMeta.profileId]?.typingIndicatorEnabled === false) continue;
        this.sendFrame(peer, frame);
      }
      return;
    }

    // Group call signaling (P2P mesh capped strictly at 8 participants)
    if (type === 'call_signal') {
      const callId = typeof msg.callId === 'string' ? msg.callId : '';
      const signalType = typeof msg.signalType === 'string' ? msg.signalType : '';
      if (!callId) return;
      const set = this.callParticipants.get(callId) ?? new Set<string>();
      if (signalType === 'call_invite' || signalType === 'call_answer' || signalType === 'call_join') {
        if (!set.has(session.profileId) && set.size >= MAX_GROUP_CALL_PARTICIPANTS) {
          this.sendFrame(
            ws,
            JSON.stringify({
              type: 'error',
              code: 'group_call_full',
              message: `Group calls are limited to ${MAX_GROUP_CALL_PARTICIPANTS} participants`,
              requestId,
            }),
          );
          return;
        }
        set.add(session.profileId);
        this.callParticipants.set(callId, set);
      } else if (signalType === 'call_end' || signalType === 'call_leave' || signalType === 'call_decline') {
        set.delete(session.profileId);
        if (set.size === 0) this.callParticipants.delete(callId);
      }
      const frame = JSON.stringify({
        ...msg,
        groupId: session.groupId,
        senderProfileId: session.profileId,
        senderSessionId: session.sessionId,
        participantCount: set.size,
        ts: Date.now(),
      });
      for (const peer of this.state.getWebSockets()) {
        if (peer === ws) continue;
        this.sendFrame(peer, frame);
      }
      return;
    }

    if (type === 'send_message') {
      if (!session.deviceId) {
        this.sendFrame(ws, JSON.stringify({ type: 'error', code: 'device_required', requestId }));
        return;
      }
      const msgId = typeof msg.id === 'string' ? msg.id : '';
      if (!/^[0-9a-f-]{36}$/i.test(msgId) || msg.encryptionVersion !== 2) {
        this.sendFrame(ws, JSON.stringify({ type: 'error', code: 'invalid_v2_payload', requestId }));
        return;
      }
      const check = validateChatEnvelope(msg);
      if (!check.ok) {
        this.sendFrame(ws, JSON.stringify({ type: 'error', code: check.error, requestId }));
        return;
      }
      const meta = await this.loadGroupMeta(session.groupId, true);
      if (!meta) return;
      if (meta.keyRotationRequired) {
        this.sendFrame(ws, JSON.stringify({ type: 'error', code: 'key_rotation_required', requestId }));
        return;
      }
      if (check.envelope.keyEpoch !== meta.keyEpoch || meta.keyEpoch < 1) {
        this.sendFrame(
          ws,
          JSON.stringify({
            type: 'error',
            code: 'key_epoch_conflict',
            currentEpoch: meta.keyEpoch,
            requestId,
          }),
        );
        return;
      }

      const now = Math.floor(Date.now() / 1000);
      const replyToId = typeof msg.replyToId === 'string' ? msg.replyToId : null;
      const effectId = typeof msg.effectId === 'string' ? msg.effectId : null;
      const expiresAt = meta.disappearingTimer > 0 ? now + meta.disappearingTimer : null;
      const senderRow = await this.db
        .prepare(
          `SELECT COALESCE(NULLIF(TRIM(gm.nickname), ''), NULLIF(TRIM(up.name), ''), up.username) AS sender_label
           FROM user_profiles up
           LEFT JOIN group_members gm
             ON gm.group_id = ? AND gm.profile_id = up.id
           WHERE up.id = ?
           LIMIT 1`,
        )
        .bind(session.groupId, session.profileId)
        .first<{ sender_label: string | null }>();
      const event = {
        type: 'group_new_message',
        messageId: msgId,
        groupId: session.groupId,
        senderId: session.profileId,
        senderLabel: senderRow?.sender_label ?? null,
        senderDeviceId: session.deviceId,
        encryptionVersion: 2,
        ciphertext: check.envelope.ciphertext,
        nonce: check.envelope.nonce,
        authTag: check.envelope.authTag,
        keyEpoch: check.envelope.keyEpoch,
        messageType: typeof msg.messageType === 'string' ? msg.messageType : 'signal',
        replyToId,
        effectId,
        isForwarded: msg.isForwarded === true,
        isPinned: false,
        createdAt: now,
        expiresAt,
      };
      const frame = JSON.stringify(event);
      for (const peer of this.state.getWebSockets()) {
        const pMeta = this.readMeta(peer);
        if (!pMeta || pMeta.deviceId === null) continue;
        this.sendFrame(peer, frame);
      }
      this.sendFrame(ws, JSON.stringify({ type: 'ack', ok: true, messageId: msgId, status: 'sent', requestId }));

      this.state.waitUntil(
        (async () => {
          try {
            await this.db.batch([
              this.db
                .prepare(
                  `INSERT OR IGNORE INTO group_messages (
                     id, group_id, sender_profile_id, sender_device_id, type,
                     reply_to_id, effect_id, v0_content, key_epoch,
                     is_forwarded, is_pinned, created_at, expires_at, vault_id
                   ) VALUES (?, ?, ?, ?, 'signal', ?, ?, ?, ?, ?, 0, ?, ?,
                     (SELECT vault_id FROM group_key_epochs WHERE group_id = ? AND epoch = ?))`,
                )
                .bind(
                  msgId,
                  session.groupId,
                  session.profileId,
                  session.deviceId,
                  replyToId,
                  effectId,
                  serializeMessageContent(
                    check.envelope.ciphertext,
                    check.envelope.nonce,
                    check.envelope.authTag,
                    check.envelope.keyEpoch,
                  ),
                  check.envelope.keyEpoch,
                  msg.isForwarded === true ? 1 : 0,
                  now,
                  expiresAt,
                  session.groupId,
                  check.envelope.keyEpoch,
                ),
              this.db
                .prepare(
                  'UPDATE groups SET last_message_at = ?, last_message_sender_profile_id = ?, updated_at = ? WHERE id = ?',
                )
                .bind(now, session.profileId, now, session.groupId),
              this.db
                .prepare(
                  `UPDATE group_user_state
                   SET unread_count = unread_count + 1, updated_at = ?
                   WHERE group_id = ? AND profile_id <> ? AND is_restricted = 0 AND is_blocked = 0`,
                )
                .bind(now, session.groupId, session.profileId),
            ]);
          } catch (error) {
            console.error('Group message persist failed', error);
            return;
          }

          const connectedProfiles = new Set<string>();
          for (const peer of this.state.getWebSockets()) {
            const pMeta = this.readMeta(peer);
            if (pMeta) connectedProfiles.add(pMeta.profileId);
          }

          const recipientsRes = await this.db
            .prepare(
              `SELECT gm.profile_id
               FROM group_members gm
               LEFT JOIN group_user_state gus
                 ON gus.group_id = gm.group_id AND gus.profile_id = gm.profile_id
               WHERE gm.group_id = ?
                 AND gm.status = 'active'
                 AND gm.profile_id <> ?
                 AND COALESCE(gus.is_muted, 0) = 0
                 AND COALESCE(gus.is_blocked, 0) = 0`,
            )
            .bind(session.groupId, session.profileId)
            .all<{ profile_id: string }>();

          const recipientIds = (recipientsRes.results ?? [])
            .map((r) => r.profile_id)
            .filter((pid) => !connectedProfiles.has(pid));

          await Promise.allSettled(
            recipientIds.map((recipientProfileId) =>
              this.pushService.sendMessagePush({
                senderProfileId: session.profileId,
                recipientProfileId,
                chatId: session.groupId,
                isGroup: true,
                recipientHasActiveSocket: false,
                messageId: msgId,
                ciphertext: check.envelope.ciphertext,
                nonce: check.envelope.nonce,
                authTag: check.envelope.authTag,
                keyEpoch: check.envelope.keyEpoch,
                senderDeviceId: session.deviceId ?? undefined,
                createdAt: now,
              }),
            ),
          );
        })(),
      );
    }
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string): Promise<void> {
    const meta = this.readMeta(ws);
    if (meta) {
      for (const [callId, set] of this.callParticipants) {
        set.delete(meta.profileId);
        if (set.size === 0) this.callParticipants.delete(callId);
      }
    }
    try {
      ws.close(code, reason);
    } catch {
      // Ignore already closed socket errors.
    }
  }
}
