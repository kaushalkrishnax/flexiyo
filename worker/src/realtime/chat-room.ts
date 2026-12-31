import { DurableObjectRealtimeAdapter } from '../adapters/durable-object.adapter.js';
import { FcmWebPushAdapter } from '../adapters/fcm-web-push.adapter.js';
import { SystemClock } from '../core/clock.js';
import { buildConfig } from '../core/config.js';
import { resolveIdOrShortId, uuidToBase62 } from '../core/base62.js';
import { createSqlDatabase, type SqlDatabase } from '../core/db.js';
import { MessageRateLimiter } from '../core/message-rate-limit.js';
import { validateChatEnvelope } from '../modules/keys/keys.validation.js';
import { PushService } from '../modules/push/push.service.js';
import { PushTursoRepository } from '../modules/push/push.turso.repository.js';
import { verifyJWT } from '../ports/crypto.port.js';
import type { DOEvent, Env, JWTPayload, MessageEffectId } from '../types.js';
import { consumeWindowBudget } from './window-budget.js';

const VALID_EFFECT_IDS = new Set<string>(['hearts', 'fire', 'water', 'pet_fur', 'sparkle']);
const ROOM_META_TTL_MS = 60_000;
const RECENT_MESSAGE_IDS_LIMIT = 500;

interface CachedRoomMeta {
  chatId: string;
  profileAId: string;
  profileBId: string;
  userAId: string;
  userBId: string;
  keyEpoch: number;
  keyRotationRequired: boolean;
  isBlocked: boolean;
  activeDeviceIds: number[];
  keyProvisionedEpoch: number;
  cachedAt: number;
}

interface SessionState {
  sessionId: string;
  userId: string;
  profileId: string;
  deviceId: number | null;
  deviceRateLimitHash?: string | null;
  connectedAt: number;
  typingCount: number;
  typingWindowStart: number;
  sendCount10s: number;
  sendWindow10s: number;
  sendCount60s: number;
  sendWindow60s: number;
  ackCount10s: number;
  ackWindow10s: number;
  ackCount60s: number;
  ackWindow60s: number;
}

interface Session extends SessionState {
  ws: WebSocket;
}

const MAX_FRAME_BYTES = 64 * 1024;
const MAX_TYPING_PER_WINDOW = 20;
const TYPING_WINDOW_MS = 10_000;
const SEND_BURST_LIMIT = 30;
const SEND_BURST_WINDOW_MS = 10_000;
const SEND_SUSTAINED_LIMIT = 180;
const SEND_SUSTAINED_WINDOW_MS = 60_000;
const ACK_BURST_LIMIT = 120;
const ACK_BURST_WINDOW_MS = 10_000;
const ACK_SUSTAINED_LIMIT = 1_200;
const ACK_SUSTAINED_WINDOW_MS = 60_000;
const CALL_SIGNAL_BURST_LIMIT = 120;
const CALL_SIGNAL_BURST_WINDOW_MS = 10_000;
const CALL_SIGNAL_SUSTAINED_LIMIT = 600;
const CALL_SIGNAL_SUSTAINED_WINDOW_MS = 60_000;
const MAX_SESSIONS_PER_USER = 8;
const SOCKET_OPEN = 1;

const PING_FRAME = '{"type":"ping"}';
const PONG_FRAME = '{"type":"pong"}';

export class ChatRoom {
  private readonly state: DurableObjectState;
  private readonly env: Env;
  private readonly db: SqlDatabase;
  private readonly realtime: DurableObjectRealtimeAdapter;
  private readonly pushService: PushService;
  private readonly messageRateLimiter = new MessageRateLimiter();
  private roomMeta: CachedRoomMeta | null = null;
  private readonly verifiedUsers = new Map<string, boolean>();
  private readonly recentMessageIds = new Set<string>();
  private readonly callSignalBudgets = new Map<
    string,
    { c10: number; w10: number; c60: number; w60: number }
  >();

  constructor(state: DurableObjectState, env: Env) {
    this.state = state;
    this.env = env;
    this.db = createSqlDatabase(env);
    const config = buildConfig(env);
    this.realtime = new DurableObjectRealtimeAdapter(env.CHAT_ROOM);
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
    state.setWebSocketAutoResponse(
      new WebSocketRequestResponsePair(PING_FRAME, PONG_FRAME),
    );
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);

    if (url.pathname === '/ws') {
      return this.handleWebSocket(request);
    }

    if (url.pathname === '/broadcast' && request.method === 'POST') {
      return this.handleBroadcast(request);
    }

    if (url.pathname === '/disconnect-device' && request.method === 'POST') {
      return this.handleDisconnectDevice(request);
    }

    return new Response('Not found', { status: 404 });
  }

  private async handleDisconnectDevice(request: Request): Promise<Response> {
    let body: unknown;
    try {
      body = await request.json();
    } catch {
      return new Response('Invalid JSON', { status: 400 });
    }
    const data = body as { userId?: unknown; deviceId?: unknown };
    if (
      typeof data.userId !== 'string' ||
      !Number.isInteger(data.deviceId) ||
      (data.deviceId as number) <= 0
    ) {
      return new Response('Invalid device target', { status: 400 });
    }
    let closed = 0;
    for (const ws of this.state.getWebSockets(data.userId)) {
      const meta = this.readMeta(ws);
      if (meta?.deviceId !== data.deviceId) continue;
      this.closeSocket(ws, 4001, 'Device revoked');
      closed++;
    }
    return Response.json({ closed });
  }

  private async handleWebSocket(request: Request): Promise<Response> {
    const upgradeHeader = request.headers.get('Upgrade');
    if (!upgradeHeader || upgradeHeader.toLowerCase() !== 'websocket') {
      return new Response('Expected WebSocket upgrade', { status: 426 });
    }

    const url = new URL(request.url);
    const token = url.searchParams.get('token');

    if (!token) {
      return new Response(
        JSON.stringify({ error: 'Missing token query parameter' }),
        { status: 401, headers: { 'Content-Type': 'application/json' } },
      );
    }

    let payload: Record<string, unknown> | null;
    try {
      payload = await verifyJWT(token, this.env.JWT_SECRET);
    } catch {
      payload = null;
    }

    if (!payload) {
      return new Response(
        JSON.stringify({ error: 'Invalid or expired token' }),
        { status: 401, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const jwtPayload = payload as unknown as JWTPayload;
    const userId = jwtPayload.sub;
    const deviceIdParam = url.searchParams.get('deviceId');
    let parsedDeviceId: number | null = null;
    if (deviceIdParam) {
      const n = Number(deviceIdParam);
      if (!Number.isInteger(n) || n <= 0) {
        return new Response(JSON.stringify({ error: 'Invalid device' }), { status: 400 });
      }
      parsedDeviceId = n;
    }

    const requestedProfileId = url.searchParams.get('profileId');
    const batchStmts = [
      jwtPayload.jti
        ? this.db.prepare('SELECT jti FROM token_revocations WHERE jti = ?').bind(jwtPayload.jti)
        : this.db.prepare('SELECT NULL AS jti WHERE 0'),
      parsedDeviceId !== null
        ? this.db
            .prepare(
              `SELECT id FROM user_sessions
               WHERE id = ? AND user_id = ? AND status = 'active' AND identity_public_key IS NOT NULL`,
            )
            .bind(parsedDeviceId, userId)
        : this.db.prepare('SELECT NULL AS id WHERE 0'),
      requestedProfileId
        ? this.db
            .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
            .bind(requestedProfileId, userId)
        : this.db
            .prepare(
              'SELECT id FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1',
            )
            .bind(userId),
    ];

    const [revokedRes, deviceRes, profileRes] = await this.db.batch(batchStmts);
    if (jwtPayload.jti && revokedRes?.results?.length) {
      return new Response(
        JSON.stringify({ error: 'Token has been revoked' }),
        { status: 401, headers: { 'Content-Type': 'application/json' } },
      );
    }

    let deviceId: number | null = null;
    if (parsedDeviceId !== null) {
      const devRow = deviceRes?.results?.[0] as { id: number } | undefined;
      if (!devRow) {
        return new Response(JSON.stringify({ error: 'Unknown or inactive device' }), { status: 403 });
      }
      deviceId = devRow.id;
    }

    const profileRow = profileRes?.results?.[0] as { id: string } | undefined;
    let profileId: string | null = profileRow?.id ?? null;
    if (!profileId) {
      const primary = await this.db
        .prepare('SELECT id FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1')
        .bind(userId)
        .first<{ id: string }>();
      profileId = primary?.id ?? null;
    }
    if (!profileId) {
      return new Response(JSON.stringify({ error: 'Profile not found' }), { status: 403 });
    }

    const existing = this.state.getWebSockets(userId);
    if (existing.length >= MAX_SESSIONS_PER_USER) {
      this.closeOldest(existing);
    }

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair) as [WebSocket, WebSocket];

    const now = Date.now();
    const deviceRateLimitHash =
      url.searchParams.get('deviceHash') ?? request.headers.get('X-Device-Rate-Limit-Hash');
    const session: SessionState = {
      sessionId: crypto.randomUUID(),
      userId,
      profileId,
      deviceId,
      deviceRateLimitHash: deviceRateLimitHash || null,
      connectedAt: now,
      typingCount: 0,
      typingWindowStart: now,
      sendCount10s: 0,
      sendWindow10s: now,
      sendCount60s: 0,
      sendWindow60s: now,
      ackCount10s: 0,
      ackWindow10s: now,
      ackCount60s: 0,
      ackWindow60s: now,
    };

    this.state.acceptWebSocket(server, [userId, profileId]);
    server.serializeAttachment(session);
    server.send(JSON.stringify({ type: 'connected', userId, profileId }));

    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    if (typeof message !== 'string') {
      this.sendFrame(ws, JSON.stringify({ type: 'error', code: 'invalid_json' }));
      return;
    }
    if (
      message.length > MAX_FRAME_BYTES ||
      new TextEncoder().encode(message).byteLength > MAX_FRAME_BYTES
    ) {
      this.closeSocket(ws, 1009, 'Frame too large');
      return;
    }

    const session = this.sessionFrom(ws);
    if (!session) return;

    await this.handleClientMessage(session, message);
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string): Promise<void> {
    try {
      ws.close(code, reason);
    } catch {
      // Ignore already closed socket errors.
    }
  }

  async webSocketError(ws: WebSocket): Promise<void> {
    try {
      ws.close(1011, 'Socket error');
    } catch {
      // Ignore already closed socket errors.
    }
  }

  private readMeta(ws: WebSocket): SessionState | null {
    const meta = ws.deserializeAttachment() as Partial<SessionState> | null;
    if (
      !meta ||
      typeof meta.userId !== 'string' ||
      typeof meta.profileId !== 'string' ||
      typeof meta.sessionId !== 'string'
    ) {
      return null;
    }
    return {
      sessionId: meta.sessionId,
      userId: meta.userId,
      profileId: meta.profileId,
      deviceId: typeof meta.deviceId === 'number' ? meta.deviceId : null,
      connectedAt: typeof meta.connectedAt === 'number' ? meta.connectedAt : 0,
      typingCount: typeof meta.typingCount === 'number' ? meta.typingCount : 0,
      typingWindowStart: typeof meta.typingWindowStart === 'number' ? meta.typingWindowStart : 0,
      sendCount10s: typeof meta.sendCount10s === 'number' ? meta.sendCount10s : 0,
      sendWindow10s: typeof meta.sendWindow10s === 'number' ? meta.sendWindow10s : 0,
      sendCount60s: typeof meta.sendCount60s === 'number' ? meta.sendCount60s : 0,
      sendWindow60s: typeof meta.sendWindow60s === 'number' ? meta.sendWindow60s : 0,
      ackCount10s: typeof meta.ackCount10s === 'number' ? meta.ackCount10s : 0,
      ackWindow10s: typeof meta.ackWindow10s === 'number' ? meta.ackWindow10s : 0,
      ackCount60s: typeof meta.ackCount60s === 'number' ? meta.ackCount60s : 0,
      ackWindow60s: typeof meta.ackWindow60s === 'number' ? meta.ackWindow60s : 0,
    };
  }

  private sessionFrom(ws: WebSocket): Session | null {
    const meta = this.readMeta(ws);
    if (!meta) {
      this.closeSocket(ws, 1008, 'Session state unavailable');
      return null;
    }
    return { ...meta, ws };
  }

  private persistSession(session: Session): void {
    try {
      session.ws.serializeAttachment({
        sessionId: session.sessionId,
        userId: session.userId,
        profileId: session.profileId,
        deviceId: session.deviceId,
        connectedAt: session.connectedAt,
        typingCount: session.typingCount,
        typingWindowStart: session.typingWindowStart,
        sendCount10s: session.sendCount10s,
        sendWindow10s: session.sendWindow10s,
        sendCount60s: session.sendCount60s,
        sendWindow60s: session.sendWindow60s,
        ackCount10s: session.ackCount10s,
        ackWindow10s: session.ackWindow10s,
        ackCount60s: session.ackCount60s,
        ackWindow60s: session.ackWindow60s,
      } satisfies SessionState);
    } catch {
      // Ignore attachment persistence failure on closing sockets.
    }
  }

  private closeOldest(sockets: WebSocket[]): void {
    let oldest: WebSocket | null = null;
    let oldestAt = Number.POSITIVE_INFINITY;
    for (const ws of sockets) {
      const at = this.readMeta(ws)?.connectedAt ?? 0;
      if (at < oldestAt) {
        oldestAt = at;
        oldest = ws;
      }
    }
    if (oldest) this.closeSocket(oldest, 1000, 'Session limit reached');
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

  private closeSocket(ws: WebSocket, code: number, reason: string): void {
    try {
      ws.close(code, reason);
    } catch {
      // Ignore already closed socket errors.
    }
  }

  private async handleBroadcast(request: Request): Promise<Response> {
    let body: unknown;
    try {
      body = await request.json();
    } catch {
      return new Response('Invalid JSON', { status: 400 });
    }

    const events: DOEvent[] = Array.isArray((body as { events?: unknown })?.events)
      ? ((body as { events: DOEvent[] }).events ?? []).slice(0, 100)
      : [];

    let delivered = 0;
    for (const event of events) {
      if (
        event.type === 'disappearing_timer_changed' ||
        event.type === 'request_accepted' ||
        event.type === 'request_rejected'
      ) {
        this.roomMeta = null;
      }
      delivered += this.broadcast(event);
    }

    return new Response(JSON.stringify({ delivered }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  broadcast(event: DOEvent): number {
    const recipients = (event as { recipients?: string[] }).recipients;
    const requiresDevice = event.type === 'new_message' || event.type === 'message_edited';
    const frame = JSON.stringify(event);

    let count = 0;
    for (const ws of this.state.getWebSockets()) {
      const meta = this.readMeta(ws);
      if (!meta) continue;
      if (recipients && !recipients.includes(meta.profileId)) continue;
      if (requiresDevice && meta.deviceId === null) continue;

      if (this.sendFrame(ws, frame)) count++;
    }

    return count;
  }

  private checkCallSignalBudget(sessionId: string): number {
    const now = Date.now();
    const cur = this.callSignalBudgets.get(sessionId) ?? {
      c10: 0,
      w10: now,
      c60: 0,
      w60: now,
    };
    const burst = consumeWindowBudget(
      { count: cur.c10, windowStart: cur.w10 },
      now,
      CALL_SIGNAL_BURST_LIMIT,
      CALL_SIGNAL_BURST_WINDOW_MS,
    );
    const sustained = consumeWindowBudget(
      { count: cur.c60, windowStart: cur.w60 },
      now,
      CALL_SIGNAL_SUSTAINED_LIMIT,
      CALL_SIGNAL_SUSTAINED_WINDOW_MS,
    );
    this.callSignalBudgets.set(sessionId, {
      c10: burst.count,
      w10: burst.windowStart,
      c60: sustained.count,
      w60: sustained.windowStart,
    });
    return Math.max(burst.retryAfterMs, sustained.retryAfterMs);
  }

  private checkSocketBudget(session: Session, kind: 'send' | 'ack'): number {
    const now = Date.now();
    if (kind === 'send') {
      const burst = consumeWindowBudget(
        { count: session.sendCount10s, windowStart: session.sendWindow10s },
        now,
        SEND_BURST_LIMIT,
        SEND_BURST_WINDOW_MS,
      );
      const sustained = consumeWindowBudget(
        { count: session.sendCount60s, windowStart: session.sendWindow60s },
        now,
        SEND_SUSTAINED_LIMIT,
        SEND_SUSTAINED_WINDOW_MS,
      );
      session.sendCount10s = burst.count;
      session.sendWindow10s = burst.windowStart;
      session.sendCount60s = sustained.count;
      session.sendWindow60s = sustained.windowStart;
      this.persistSession(session);
      return Math.max(burst.retryAfterMs, sustained.retryAfterMs);
    }

    const burst = consumeWindowBudget(
      { count: session.ackCount10s, windowStart: session.ackWindow10s },
      now,
      ACK_BURST_LIMIT,
      ACK_BURST_WINDOW_MS,
    );
    const sustained = consumeWindowBudget(
      { count: session.ackCount60s, windowStart: session.ackWindow60s },
      now,
      ACK_SUSTAINED_LIMIT,
      ACK_SUSTAINED_WINDOW_MS,
    );
    session.ackCount10s = burst.count;
    session.ackWindow10s = burst.windowStart;
    session.ackCount60s = sustained.count;
    session.ackWindow60s = sustained.windowStart;
    this.persistSession(session);
    return Math.max(burst.retryAfterMs, sustained.retryAfterMs);
  }

  private async handleClientMessage(session: Session, data: string): Promise<void> {
    let msg: { type?: string; messageId?: string; requestId?: string } | null = null;
    try {
      msg = JSON.parse(data) as { type?: string; messageId?: string; requestId?: string };
    } catch {
      this.sendFrame(session.ws, JSON.stringify({ type: 'error', code: 'invalid_json' }));
      return;
    }
    if (!msg || typeof msg.type !== 'string') {
      this.sendFrame(
        session.ws,
        JSON.stringify({
          type: 'error',
          code: 'invalid_event',
          requestId: msg?.requestId,
        }),
      );
      return;
    }

    const requestId = typeof msg.requestId === 'string' ? msg.requestId : undefined;

    if (
      msg.type === 'delivery_ack' &&
      typeof msg.messageId === 'string' &&
      msg.messageId.length <= 128
    ) {
      const retryAfterMs = this.checkSocketBudget(session, 'ack');
      if (retryAfterMs > 0) {
        this.sendFrame(
          session.ws,
          JSON.stringify({
            type: 'error',
            requestId,
            code: 'rate_limited',
            retryAfterMs,
          }),
        );
        return;
      }
      await this.handleDeliveryAck(session.profileId, msg.messageId, session.deviceId);
      if (requestId) {
        this.sendFrame(session.ws, JSON.stringify({ type: 'ack', requestId, ok: true }));
      }
      return;
    }

    if (msg.type === 'typing_start' || msg.type === 'typing_stop') {
      const now = Date.now();
      if (now - session.typingWindowStart > TYPING_WINDOW_MS) {
        session.typingCount = 0;
        session.typingWindowStart = now;
      }
      session.typingCount++;
      this.persistSession(session);
      if (session.typingCount > MAX_TYPING_PER_WINDOW) return;

      const typingEvent = JSON.stringify({ type: msg.type, userId: session.profileId });
      for (const peer of this.state.getWebSockets()) {
        const meta = this.readMeta(peer);
        if (!meta || meta.profileId === session.profileId) continue;
        this.sendFrame(peer, typingEvent);
      }
      return;
    }

    if (msg.type === 'p2p_signal') {
      const retryAfterMs = this.checkSocketBudget(session, 'send');
      if (retryAfterMs > 0) {
        this.sendFrame(
          session.ws,
          JSON.stringify({
            type: 'error',
            requestId,
            code: 'rate_limited',
            retryAfterMs,
          }),
        );
        return;
      }
      const payload = msg as Record<string, unknown>;
      const relayEvent = JSON.stringify({
        type: 'p2p_signal',
        transferId: typeof payload.transferId === 'string' ? payload.transferId : '',
        messageId: typeof payload.messageId === 'string' ? payload.messageId : '',
        signalType: typeof payload.signalType === 'string' ? payload.signalType : '',
        sdp: typeof payload.sdp === 'string' ? payload.sdp : '',
        sdpType: typeof payload.sdpType === 'string' ? payload.sdpType : '',
        iceComplete: payload.iceComplete === true,
        senderProfileId: session.profileId,
      });
      for (const peer of this.state.getWebSockets()) {
        const meta = this.readMeta(peer);
        if (!meta || meta.profileId === session.profileId) continue;
        this.sendFrame(peer, relayEvent);
      }
      if (requestId) {
        this.sendFrame(session.ws, JSON.stringify({ type: 'ack', requestId, ok: true }));
      }
      return;
    }

    if (msg.type === 'call_signal') {
      const retryAfterMs = this.checkCallSignalBudget(session.sessionId);
      if (retryAfterMs > 0) {
        this.sendFrame(
          session.ws,
          JSON.stringify({
            type: 'error',
            requestId,
            code: 'rate_limited',
            retryAfterMs,
          }),
        );
        return;
      }
      const payload = msg as Record<string, unknown>;
      const allowedSignals = new Set([
        'call_invite',
        'call_answer',
        'call_decline',
        'call_cancel',
        'call_end',
        'call_offer',
        'call_sdp_answer',
        'call_ice_candidate',
        'call_media_state',
      ]);
      const signalType =
        typeof payload.signalType === 'string' ? payload.signalType : '';
      if (!allowedSignals.has(signalType)) {
        return;
      }
      const relayEvent = JSON.stringify({
        type: 'call_signal',
        callId: typeof payload.callId === 'string' ? payload.callId : '',
        chatId: typeof payload.chatId === 'string' ? payload.chatId : '',
        callType: payload.callType === 'video' ? 'video' : 'voice',
        signalType,
        sdp: typeof payload.sdp === 'string' ? payload.sdp : '',
        sdpType: typeof payload.sdpType === 'string' ? payload.sdpType : '',
        candidate: payload.candidate ?? null,
        iceRestart: payload.iceRestart === true,
        cameraOn: payload.cameraOn === true,
        micOn: payload.micOn !== false,
        screenSharing: payload.screenSharing === true,
        reason: typeof payload.reason === 'string' ? payload.reason : '',
        callerUsername:
          typeof payload.callerUsername === 'string' ? payload.callerUsername : '',
        callerDisplayName:
          typeof payload.callerDisplayName === 'string' ? payload.callerDisplayName : '',
        callerAvatarUrl:
          typeof payload.callerAvatarUrl === 'string' ? payload.callerAvatarUrl : '',
        senderProfileId: session.profileId,
        senderSessionId: session.sessionId,
        ts: Date.now(),
      });
      const notifySiblings =
        signalType === 'call_answer' || signalType === 'call_decline';
      for (const peer of this.state.getWebSockets()) {
        if (peer === session.ws) continue;
        const meta = this.readMeta(peer);
        if (!meta) continue;
        if (!notifySiblings && meta.profileId === session.profileId) continue;
        this.sendFrame(peer, relayEvent);
      }
      if (requestId) {
        this.sendFrame(
          session.ws,
          JSON.stringify({ type: 'ack', requestId, ok: true }),
        );
      }
      return;
    }

    if (msg.type === 'ping') {
      this.sendFrame(session.ws, JSON.stringify({ type: 'pong', requestId }));
      return;
    }

    if (msg.type === 'send_message') {
      const retryAfterMs = this.checkSocketBudget(session, 'send');
      if (retryAfterMs > 0) {
        this.sendFrame(
          session.ws,
          JSON.stringify({
            type: 'error',
            requestId,
            code: 'rate_limited',
            retryAfterMs,
            message: 'Message send rate is temporarily limited. Retry the same message shortly.',
          }),
        );
        return;
      }
      await this.handleSendMessage(session, msg as Record<string, unknown>, requestId);
      return;
    }

    this.sendFrame(
      session.ws,
      JSON.stringify({
        type: 'error',
        requestId,
        code: 'unsupported_event',
        eventType: msg.type,
      }),
    );
  }

  private async handleDeliveryAck(
    recipientId: string,
    messageId: string,
    deviceId: number | null,
  ): Promise<void> {
    const now = Math.floor(Date.now() / 1000);
    try {
      const updated = await this.db
        .prepare(
          `UPDATE messages SET delivered_at = COALESCE(delivered_at, ?)
           WHERE id = ? AND sender_profile_id <> ? AND delivered_at IS NULL
           RETURNING sender_profile_id`,
        )
        .bind(now, messageId, recipientId)
        .first<{ sender_profile_id: string }>();

      if (!updated) return;

      this.sendToProfile(updated.sender_profile_id, {
        type: 'message_delivered',
        messageId,
        recipientId,
        ...(deviceId == null ? {} : { recipientDeviceId: deviceId }),
        deliveredAt: now,
      });
    } catch (error) {
      console.error('Delivery acknowledgement failed', error);
    }
  }

  async handleSendMessage(
    session: Session,
    msg: Record<string, unknown>,
    requestId?: string,
  ): Promise<void> {
    const sendAck = (payload: Record<string, unknown>) => {
      const sent = this.sendFrame(session.ws, JSON.stringify({ ...payload, requestId }));
      if (sent && payload.type === 'error') {
        console.warn(
          `send_message rejected user=${session.userId} device=${session.deviceId}: ${JSON.stringify(payload)}`,
        );
      }
    };

    try {
      await this.persistMessage(session, msg, sendAck);
    } catch (error) {
      console.error('WebSocket message send failed', error);
      sendAck({ type: 'error', code: 'send_failed', message: 'Message could not be sent' });
    }
  }

  private rememberMessageId(msgId: string): void {
    if (this.recentMessageIds.size >= RECENT_MESSAGE_IDS_LIMIT) {
      const oldest = this.recentMessageIds.values().next().value;
      if (oldest) this.recentMessageIds.delete(oldest);
    }
    this.recentMessageIds.add(msgId);
  }

  private async getOrLoadRoomMeta(
    rawChatId: string,
    profileId: string,
    forceRefresh = false,
  ): Promise<CachedRoomMeta | null> {
    const chatId = resolveIdOrShortId(rawChatId) ?? rawChatId;
    const now = Date.now();
    if (!forceRefresh) {
      if (!this.roomMeta) {
        const stored = await this.state.storage.get<CachedRoomMeta>('room_meta');
        if (stored && stored.chatId === chatId) {
          this.roomMeta = stored;
        }
      }
      if (
        this.roomMeta &&
        this.roomMeta.chatId === chatId &&
        now - this.roomMeta.cachedAt <= ROOM_META_TTL_MS
      ) {
        return this.roomMeta;
      }
    }

    const row = await this.db
      .prepare(
        `SELECT
           c.profile_a_id,
           c.profile_b_id,
           c.key_epoch,
           c.key_rotation_required,
           pa.user_id AS user_a_id,
           pb.user_id AS user_b_id,
           EXISTS (
             SELECT 1 FROM user_blocks ub
             WHERE (ub.blocker_id = pa.user_id AND ub.blocked_id = pb.user_id)
                OR (ub.blocker_id = pb.user_id AND ub.blocked_id = pa.user_id)
           ) AS is_blocked
         FROM chats c
         JOIN user_profiles pa ON pa.id = c.profile_a_id
         JOIN user_profiles pb ON pb.id = c.profile_b_id
         WHERE c.id = ? AND (c.profile_a_id = ? OR c.profile_b_id = ?)
         LIMIT 1`,
      )
      .bind(chatId, profileId, profileId)
      .first<{
        profile_a_id: string;
        profile_b_id: string;
        key_epoch: number;
        key_rotation_required: number;
        user_a_id: string;
        user_b_id: string;
        is_blocked: number;
      }>();

    if (!row) return null;

    const [devicesRes, coverageRes] = await this.db.batch([
      this.db
        .prepare(
          `SELECT id, user_id FROM user_sessions
           WHERE user_id IN (?, ?) AND status = 'active' AND identity_public_key IS NOT NULL`,
        )
        .bind(row.user_a_id, row.user_b_id),
      this.db
        .prepare(
          `SELECT
             (SELECT COUNT(*) FROM user_sessions
              WHERE user_id = ? AND status = 'active' AND identity_public_key IS NOT NULL) AS a_count,
             (SELECT COUNT(*) FROM user_sessions
              WHERE user_id = ? AND status = 'active' AND identity_public_key IS NOT NULL) AS b_count,
             (SELECT COUNT(*) FROM device_key_envelopes e
              JOIN user_sessions d ON d.id = e.recipient_device_id
              WHERE e.chat_id = ? AND e.epoch = ?
                AND d.user_id IN (?, ?) AND d.status = 'active'
                AND d.identity_public_key IS NOT NULL) AS envelope_count`,
        )
        .bind(
          row.user_a_id,
          row.user_b_id,
          chatId,
          row.key_epoch,
          row.user_a_id,
          row.user_b_id,
        ),
    ]);

    const activeDevices = (devicesRes?.results ?? []) as Array<{ id: number; user_id: string }>;
    const coverage = coverageRes?.results?.[0] as
      | { a_count: number; b_count: number; envelope_count: number }
      | undefined;

    const provisioned =
      coverage != null &&
      activeDevices.length >= 1 &&
      activeDevices.length === coverage.envelope_count;

    const meta: CachedRoomMeta = {
      chatId,
      profileAId: row.profile_a_id,
      profileBId: row.profile_b_id,
      userAId: row.user_a_id,
      userBId: row.user_b_id,
      keyEpoch: row.key_epoch,
      keyRotationRequired: row.key_rotation_required === 1,
      isBlocked: row.is_blocked === 1,
      activeDeviceIds: activeDevices.map((d) => d.id),
      keyProvisionedEpoch: provisioned ? row.key_epoch : -1,
      cachedAt: now,
    };

    this.roomMeta = meta;
    this.state.waitUntil(this.state.storage.put('room_meta', meta));
    return meta;
  }

  private async isEmailVerified(userId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT email FROM users WHERE id = ? LIMIT 1')
      .bind(userId)
      .first<{ email: string | null }>();
    return Boolean(row?.email && row.email.trim().length > 0);
  }

  private async persistMessage(
    session: Session,
    msg: Record<string, unknown>,
    sendAck: (payload: Record<string, unknown>) => void,
  ): Promise<void> {
    const userId = session.userId;
    const profileId = session.profileId;
    const deviceId = session.deviceId;
    if (!deviceId) {
      sendAck({ type: 'error', code: 'device_required', message: 'Device registration required' });
      return;
    }

    const rawChatId = typeof msg.chatId === 'string' ? msg.chatId : null;
    const targetChatId = rawChatId ? (resolveIdOrShortId(rawChatId) ?? rawChatId) : null;
    if (!targetChatId) {
      sendAck({ type: 'error', code: 'invalid_chat', message: 'chatId required' });
      return;
    }

    const msgId = typeof msg.id === 'string' ? msg.id : null;
    if (!msgId) {
      sendAck({ type: 'error', code: 'invalid_message_id', message: 'id required' });
      return;
    }

    const rawRecipientId = typeof msg.recipientId === 'string' ? msg.recipientId : null;
    const recipientId = rawRecipientId ? (resolveIdOrShortId(rawRecipientId) ?? rawRecipientId) : null;
    const replyToId = typeof msg.replyToId === 'string' ? msg.replyToId : null;
    const mediaId = typeof msg.mediaId === 'string' ? msg.mediaId : null;
    const rawMediaIds = Array.isArray(msg.mediaIds)
      ? msg.mediaIds.filter((v): v is string => typeof v === 'string' && v.length > 0)
      : [];
    const attachedMediaIds = [
      ...new Set([...(mediaId ? [mediaId] : []), ...rawMediaIds]),
    ].slice(0, 10);
    const rawEffectId = typeof msg.effectId === 'string' ? msg.effectId : null;
    if (rawEffectId && !VALID_EFFECT_IDS.has(rawEffectId)) {
      sendAck({ type: 'error', code: 'invalid_effect', message: 'Invalid message effect' });
      return;
    }
    const effectId = rawEffectId as MessageEffectId | null;
    const declaredType = msg.messageType === 'gif' ? 'gif' : 'signal';

    if (msg.encryptionVersion !== 2) {
      sendAck({ type: 'error', code: 'invalid_v2_payload', message: 'encryptionVersion 2 required' });
      return;
    }

    const ciphertext = msg.ciphertext;
    const nonce = msg.nonce;
    const authTag = msg.authTag;
    const keyEpoch = msg.keyEpoch;
    if (
      !/^[0-9a-f-]{36}$/i.test(msgId) ||
      typeof ciphertext !== 'string' ||
      typeof nonce !== 'string' ||
      typeof authTag !== 'string' ||
      typeof keyEpoch !== 'number'
    ) {
      sendAck({ type: 'error', code: 'invalid_v2_payload' });
      return;
    }

    const envelope = validateChatEnvelope({ ciphertext, nonce, authTag, keyEpoch });
    if (!envelope.ok) {
      sendAck({ type: 'error', code: envelope.error });
      return;
    }

    if (this.recentMessageIds.has(msgId)) {
      sendAck({ type: 'ack', ok: true, messageId: msgId, status: 'already_committed' });
      return;
    }

    let meta = await this.getOrLoadRoomMeta(targetChatId, profileId);
    if (!meta) {
      sendAck({ type: 'error', code: 'forbidden', message: 'Chat not found' });
      return;
    }

    if (
      keyEpoch !== meta.keyEpoch ||
      !meta.activeDeviceIds.includes(deviceId) ||
      meta.keyProvisionedEpoch !== keyEpoch
    ) {
      meta = await this.getOrLoadRoomMeta(targetChatId, profileId, true);
      if (!meta) {
        sendAck({ type: 'error', code: 'forbidden', message: 'Chat not found' });
        return;
      }
    }

    const expectedRecipient =
      meta.profileAId === profileId ? meta.profileBId : meta.profileAId;
    if (recipientId !== expectedRecipient) {
      sendAck({ type: 'error', code: 'invalid_recipient', message: 'Invalid recipientId' });
      return;
    }

    if (meta.isBlocked) {
      sendAck({
        type: 'error',
        code: 'blocked',
        message: 'Messaging is blocked for this chat',
      });
      return;
    }

    if (meta.keyRotationRequired) {
      sendAck({ type: 'error', code: 'key_rotation_required' });
      return;
    }
    if (keyEpoch !== meta.keyEpoch || meta.keyEpoch < 1) {
      sendAck({ type: 'error', code: 'key_epoch_conflict', currentEpoch: meta.keyEpoch });
      return;
    }
    if (!meta.activeDeviceIds.includes(deviceId)) {
      sendAck({ type: 'error', code: 'device_required' });
      return;
    }
    if (meta.keyProvisionedEpoch !== keyEpoch) {
      sendAck({ type: 'error', code: 'chat_keys_not_provisioned' });
      return;
    }

    const needsEmailCheck =
      effectId != null || attachedMediaIds.length > 0 || declaredType === 'gif';
    if (needsEmailCheck) {
      let verified = this.verifiedUsers.get(userId);
      if (verified === undefined) {
        verified = await this.isEmailVerified(userId);
        if (verified) this.verifiedUsers.set(userId, true);
      }
      if (!verified) {
        sendAck({
          type: 'error',
          code: 'EMAIL_VERIFICATION_REQUIRED',
          message: 'Verify your email to use media, GIFs, or message effects',
        });
        return;
      }
    }

    for (const mid of attachedMediaIds) {
      const mediaRow = await this.db
        .prepare(
          `SELECT id FROM media
           WHERE id = ? AND chat_id = ? AND sender_profile_id = ? AND attached = 0`,
        )
        .bind(mid, targetChatId, profileId)
        .first<{ id: string }>();
      if (!mediaRow) {
        sendAck({ type: 'error', code: 'invalid_media' });
        return;
      }
    }

    const rateLimit = await this.messageRateLimiter.checkAndConsume({
      userId,
      chatId: targetChatId,
      ciphertext,
      deviceRateLimitHash: session.deviceRateLimitHash,
    });
    if (!rateLimit.allowed) {
      sendAck({
        type: 'error',
        code: 'RATE_LIMITED',
        retryAfterMs: rateLimit.retryAfterMs ?? 5000,
        message: 'Too many messages. Please slow down.',
      });
      return;
    }

    const senderUserId = meta.profileAId === profileId ? meta.userAId : meta.userBId;
    const recipientUserId = meta.profileAId === expectedRecipient ? meta.userAId : meta.userBId;
    const now = Math.floor(Date.now() / 1000);
    const expiresAt = null;

    this.rememberMessageId(msgId);

    const event: DOEvent = {
      type: 'new_message',
      messageId: msgId,
      chatId: uuidToBase62(targetChatId),
      senderId: profileId,
      senderDeviceId: deviceId,
      recipients: [profileId, expectedRecipient],
      encryptionVersion: 2,
      ciphertext,
      nonce,
      authTag,
      keyEpoch,
      messageType: declaredType,
      replyToId,
      effectId: effectId ?? null,
      createdAt: now,
      expiresAt,
    };
    this.broadcast(event);
    sendAck({ type: 'ack', ok: true, messageId: msgId, status: 'sent' });

    const persistStatements = [
      this.db
        .prepare(
          `INSERT OR IGNORE INTO messages
             (id, chat_id, sender_profile_id, sender_device_id, type,
              reply_to_id, effect_id, created_at, expires_at,
              ciphertext, nonce, auth_tag, key_epoch)
           VALUES (?, ?, ?, ?, 'signal', ?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(
          msgId,
          targetChatId,
          profileId,
          deviceId,
          replyToId,
          effectId,
          now,
          expiresAt,
          ciphertext,
          nonce,
          authTag,
          keyEpoch,
        ),
      this.db
        .prepare(
          'UPDATE chats SET last_message_at = ?, last_message_sender_profile_id = ? WHERE id = ?',
        )
        .bind(now, profileId, targetChatId),
      this.db
        .prepare(
          `INSERT INTO chat_user_state (chat_id, profile_id, unread_count)
           VALUES (?, ?, 1)
           ON CONFLICT(chat_id, profile_id) DO UPDATE SET
             unread_count = chat_user_state.unread_count + 1`,
        )
        .bind(targetChatId, expectedRecipient),
      this.db
        .prepare(
          `INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count)
           VALUES (?, ?, 0)`,
        )
        .bind(targetChatId, profileId),
      ...attachedMediaIds.map((mid) =>
        this.db
          .prepare(
            'UPDATE media SET attached = 1 WHERE id = ? AND chat_id = ? AND sender_profile_id = ?',
          )
          .bind(mid, targetChatId, profileId),
      ),
    ];

    this.state.waitUntil(
      (async () => {
        try {
          await this.db.batch(persistStatements);
        } catch (error) {
          console.error(
            JSON.stringify({
              event: 'chat_message_persist_failed',
              chatId: targetChatId,
              messageId: msgId,
              senderProfileId: profileId,
              error: error instanceof Error ? error.message : String(error),
            }),
          );
          return;
        }

        let activeUsers = new Set<string>();
        try {
          const inboxUsers = [...new Set([senderUserId, recipientUserId])];
          activeUsers = await this.realtime.notifyInboxes(inboxUsers, (targetUserId) => [
            {
              type: 'inbox_message',
              chatId: uuidToBase62(targetChatId),
              senderId: profileId,
              preview: 'New message',
              lastMessageAt: now,
              isIncoming: targetUserId !== senderUserId,
            },
          ]);
        } catch {
          // Inbox list stays repairable via resynchronization.
        }

        await this.pushService.sendMessagePush({
          senderProfileId: profileId,
          recipientProfileId: expectedRecipient,
          chatId: targetChatId,
          recipientHasActiveSocket: activeUsers.has(recipientUserId),
          messageId: msgId,
          ciphertext,
          nonce,
          authTag,
          keyEpoch,
          senderDeviceId: deviceId,
          createdAt: now,
        });
      })(),
    );
  }

  private sendToProfile(profileId: string, event: Record<string, unknown>): void {
    const frame = JSON.stringify(event);
    for (const ws of this.state.getWebSockets(profileId)) {
      this.sendFrame(ws, frame);
    }
  }
}
