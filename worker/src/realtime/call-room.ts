import { createSqlDatabase, type SqlDatabase } from '../core/db.js';
import { DurableObjectRealtimeAdapter } from '../adapters/durable-object.adapter.js';
import { verifyJWT } from '../ports/crypto.port.js';
import type { Env, JWTPayload } from '../types.js';

const MAX_CALL_PARTICIPANTS = 8;
const MAX_FRAME_BYTES = 64 * 1024;
const SOCKET_OPEN = 1;
const STALE_DISCONNECT_GRACE_MS = 15_000;
const RING_TIMEOUT_MS = 45_000;
const PING_FRAME = '{"type":"ping"}';
const PONG_FRAME = '{"type":"pong"}';

type CallMode = 'audio' | 'video';
type CallOriginType = 'chat' | 'group';
type CallTransport = 'p2p' | 'sfu' | 'agora';

interface CallRoomMeta {
  callId: string;
  originChatId: string;
  originType: CallOriginType;
  mode: CallMode;
  isGroupCall: boolean;
  transport: CallTransport;
  screenShareProfileId: string | null;
  startedAt: number;
  createdByProfileId: string;
}

interface JoinedParticipant {
  profileId: string;
  userId: string;
  username: string;
  displayName: string;
  avatarUrl: string;
  joinedAt: number;
  cameraOn: boolean;
  micOn: boolean;
  screenSharing: boolean;
  disconnectedAt: number | null;
}

interface RingingParticipant {
  profileId: string;
  inviterProfileId: string;
  inviteChatId: string;
  ringStartedAt: number;
}

interface CallSessionAttachment {
  sessionId: string;
  userId: string;
  profileId: string;
  callId: string;
  username: string;
  displayName: string;
  avatarUrl: string;
}

export class CallRoom {
  private readonly state: DurableObjectState;
  private readonly env: Env;
  private readonly db: SqlDatabase;
  private readonly realtime: DurableObjectRealtimeAdapter;
  private meta: CallRoomMeta | null = null;
  private participants = new Map<string, JoinedParticipant>();
  private ringing = new Map<string, RingingParticipant>();
  private loaded = false;

  constructor(state: DurableObjectState, env: Env) {
    this.state = state;
    this.env = env;
    this.db = createSqlDatabase(env);
    this.realtime = new DurableObjectRealtimeAdapter(env.CHAT_ROOM);
    state.setWebSocketAutoResponse(new WebSocketRequestResponsePair(PING_FRAME, PONG_FRAME));
  }

  private async ensureLoaded(): Promise<void> {
    if (this.loaded) return;
    this.meta = (await this.state.storage.get<CallRoomMeta>('meta')) ?? null;
    const savedParticipants =
      (await this.state.storage.get<Array<[string, JoinedParticipant]>>('participants')) ?? [];
    this.participants = new Map(savedParticipants);
    const savedRinging =
      (await this.state.storage.get<Array<[string, RingingParticipant]>>('ringing')) ?? [];
    this.ringing = new Map(savedRinging);
    this.loaded = true;
  }

  private async saveState(): Promise<void> {
    await this.state.storage.put({
      meta: this.meta,
      participants: Array.from(this.participants.entries()),
      ringing: Array.from(this.ringing.entries()),
    });
  }

  async fetch(request: Request): Promise<Response> {
    await this.ensureLoaded();
    const url = new URL(request.url);

    if (url.pathname === '/ws') {
      return this.handleWebSocket(request);
    }
    if (url.pathname === '/state' && request.method === 'GET') {
      return Response.json(this.buildSnapshot());
    }
    if (url.pathname === '/init' && request.method === 'POST') {
      return this.handleInit(request);
    }
    if (url.pathname === '/invite' && request.method === 'POST') {
      return this.handleInvite(request);
    }
    if (url.pathname === '/ring' && request.method === 'POST') {
      return this.handleRing(request);
    }
    if (url.pathname === '/cancel-invite' && request.method === 'POST') {
      return this.handleCancelInvite(request);
    }
    if (url.pathname === '/end' && request.method === 'POST') {
      return this.handleForceEnd();
    }
    return new Response('Not found', { status: 404 });
  }

  private async handleInit(request: Request): Promise<Response> {
    let body: Partial<CallRoomMeta>;
    try {
      body = (await request.json()) as Partial<CallRoomMeta>;
    } catch {
      return Response.json({ error: 'Invalid JSON' }, { status: 400 });
    }
    if (!body.callId || !body.originChatId || !body.originType || !body.createdByProfileId) {
      return Response.json({ error: 'Missing required fields' }, { status: 400 });
    }
    if (!this.meta) {
      const nowSec = Math.floor(Date.now() / 1000);
      this.meta = {
        callId: body.callId,
        originChatId: body.originChatId,
        originType: body.originType,
        mode: body.mode === 'video' ? 'video' : 'audio',
        isGroupCall: body.originType === 'group' || body.isGroupCall === true,
        transport: body.transport ?? 'p2p',
        screenShareProfileId: null,
        startedAt: body.startedAt ?? nowSec,
        createdByProfileId: body.createdByProfileId,
      };
      await this.saveState();
      await this.syncOriginState(true);
    }
    return Response.json(this.buildSnapshot());
  }

  private async handleInvite(request: Request): Promise<Response> {
    let body: {
      inviteeProfileId?: string;
      inviterProfileId?: string;
      inviteChatId?: string;
    };
    try {
      body = (await request.json()) as typeof body;
    } catch {
      return Response.json({ error: 'Invalid JSON' }, { status: 400 });
    }
    if (!this.meta) {
      return Response.json({ error: 'call_not_found' }, { status: 404 });
    }
    if (!body.inviteeProfileId || !body.inviterProfileId || !body.inviteChatId) {
      return Response.json({ error: 'Missing invite fields' }, { status: 400 });
    }
    if (
      !this.participants.has(body.inviteeProfileId) &&
      this.participants.size >= MAX_CALL_PARTICIPANTS
    ) {
      return Response.json({ error: 'call_full' }, { status: 409 });
    }

    // Dynamic promotion to group call as soon as a third person is invited.
    const willBeGroup =
      this.meta.originType === 'group' ||
      this.meta.isGroupCall ||
      this.participants.size >= 2 ||
      (this.participants.size >= 1 && !this.participants.has(body.inviteeProfileId));
    if (willBeGroup && !this.meta.isGroupCall) {
      this.meta.isGroupCall = true;
    }

    this.ringing.set(body.inviteeProfileId, {
      profileId: body.inviteeProfileId,
      inviterProfileId: body.inviterProfileId,
      inviteChatId: body.inviteChatId,
      ringStartedAt: Date.now(),
    });
    await this.saveState();
    await this.syncOriginState(true);
    await this.state.storage.setAlarm(Date.now() + RING_TIMEOUT_MS);

    this.broadcast({
      type: 'call_invite_updated',
      callId: this.meta.callId,
      isGroupCall: this.meta.isGroupCall,
      participantCount: this.participants.size,
      ringing: Array.from(this.ringing.values()),
    });

    return Response.json({
      ok: true,
      isGroupCall: this.meta.isGroupCall,
      participantCount: this.participants.size,
      ringingProfileIds: Array.from(this.ringing.keys()),
    });
  }

  private async handleRing(request: Request): Promise<Response> {
    let body: {
      inviteeProfileId?: string;
      inviterProfileId?: string;
      inviteChatId?: string;
    };
    try {
      body = (await request.json()) as typeof body;
    } catch {
      return Response.json({ error: 'Invalid JSON' }, { status: 400 });
    }
    if (!this.meta) {
      return Response.json({ error: 'call_not_found' }, { status: 404 });
    }
    if (!body.inviteeProfileId || !body.inviterProfileId || !body.inviteChatId) {
      return Response.json({ error: 'Missing invite fields' }, { status: 400 });
    }
    if (
      !this.participants.has(body.inviteeProfileId) &&
      this.participants.size >= MAX_CALL_PARTICIPANTS
    ) {
      return Response.json({ error: 'call_full' }, { status: 409 });
    }
    this.ringing.set(body.inviteeProfileId, {
      profileId: body.inviteeProfileId,
      inviterProfileId: body.inviterProfileId,
      inviteChatId: body.inviteChatId,
      ringStartedAt: Date.now(),
    });
    await this.saveState();
    await this.state.storage.setAlarm(Date.now() + RING_TIMEOUT_MS);
    return Response.json({
      ok: true,
      isGroupCall: this.meta.isGroupCall,
      participantCount: this.participants.size,
    });
  }

  private async handleCancelInvite(request: Request): Promise<Response> {
    let body: { inviteeProfileId?: string };
    try {
      body = (await request.json()) as typeof body;
    } catch {
      return Response.json({ error: 'Invalid JSON' }, { status: 400 });
    }
    if (!this.meta || !body.inviteeProfileId) {
      return Response.json({ ok: true });
    }
    this.ringing.delete(body.inviteeProfileId);
    await this.saveState();
    this.broadcast({
      type: 'call_invite_updated',
      callId: this.meta.callId,
      isGroupCall: this.meta.isGroupCall,
      participantCount: this.participants.size,
      ringing: Array.from(this.ringing.values()),
    });
    return Response.json({ ok: true });
  }

  private async handleForceEnd(): Promise<Response> {
    if (!this.meta) return Response.json({ ok: true });
    await this.endCallInternal();
    return Response.json({ ok: true });
  }

  private async handleWebSocket(request: Request): Promise<Response> {
    const upgradeHeader = request.headers.get('Upgrade');
    if (!upgradeHeader || upgradeHeader.toLowerCase() !== 'websocket') {
      return new Response('Expected WebSocket upgrade', { status: 426 });
    }
    const url = new URL(request.url);
    const token = url.searchParams.get('token');
    const callId = url.searchParams.get('callId');
    const profileId = url.searchParams.get('profileId');
    if (!token || !callId || !profileId) {
      return Response.json({ error: 'Missing required parameters' }, { status: 400 });
    }

    let payload: Record<string, unknown> | null = null;
    try {
      payload = await verifyJWT(token, this.env.JWT_SECRET);
    } catch {
      payload = null;
    }
    if (!payload) {
      return Response.json({ error: 'Invalid or expired token' }, { status: 401 });
    }
    const jwtPayload = payload as unknown as JWTPayload;

    const existing = this.participants.get(profileId);
    if (!existing && this.participants.size >= MAX_CALL_PARTICIPANTS) {
      return Response.json(
        { error: 'call_full', message: 'Call is full (maximum 8 participants)' },
        { status: 409 },
      );
    }

    const profileRow = await this.db
      .prepare('SELECT username, name, avatar_url FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
      .bind(profileId, jwtPayload.sub)
      .first<{ username: string; name: string | null; avatar_url: string | null }>();
    if (!profileRow) {
      return Response.json({ error: 'Forbidden' }, { status: 403 });
    }
    if (!this.meta || this.meta.callId !== callId) {
      return Response.json({ error: 'call_not_found' }, { status: 404 });
    }
    const isOriginMember = this.meta.originType === 'group'
      ? Boolean(
          await this.db
            .prepare(
              "SELECT 1 FROM group_members WHERE group_id = ? AND profile_id = ? AND status = 'active' LIMIT 1",
            )
            .bind(this.meta.originChatId, profileId)
            .first(),
        )
      : Boolean(
          await this.db
            .prepare(
              'SELECT 1 FROM chats WHERE id = ? AND (profile_a_id = ? OR profile_b_id = ?) LIMIT 1',
            )
            .bind(this.meta.originChatId, profileId, profileId)
            .first(),
        );
    if (
      !this.participants.has(profileId) &&
      !this.ringing.has(profileId) &&
      !isOriginMember
    ) {
      return Response.json({ error: 'Forbidden' }, { status: 403 });
    }

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair) as [WebSocket, WebSocket];
    const attachment: CallSessionAttachment = {
      sessionId: crypto.randomUUID(),
      userId: jwtPayload.sub,
      profileId,
      callId,
      username: profileRow.username,
      displayName: profileRow.name?.trim() || profileRow.username,
      avatarUrl: profileRow.avatar_url ?? '',
    };
    this.state.acceptWebSocket(server, [jwtPayload.sub, profileId]);
    server.serializeAttachment(attachment);

    const nowMs = Date.now();
    const wasRinging = this.ringing.delete(profileId);
    if (existing) {
      existing.disconnectedAt = null;
    } else {
      this.participants.set(profileId, {
        profileId,
        userId: jwtPayload.sub,
        username: attachment.username,
        displayName: attachment.displayName,
        avatarUrl: attachment.avatarUrl,
        joinedAt: nowMs,
        cameraOn: this.meta?.mode === 'video',
        micOn: true,
        screenSharing: false,
        disconnectedAt: null,
      });
    }

    if (this.meta && this.participants.size > 2 && !this.meta.isGroupCall) {
      this.meta.isGroupCall = true;
    }

    await this.saveState();
    await this.syncParticipantRow(profileId, 'joined', Math.floor(nowMs / 1000));
    await this.syncOriginState(true);

    this.sendFrame(server, JSON.stringify({ type: 'call_snapshot', ...this.buildSnapshot() }));
    this.broadcastExcept(server, {
      type: 'participant_joined',
      callId,
      participant: this.participants.get(profileId),
      isGroupCall: this.meta?.isGroupCall ?? false,
      participantCount: this.participants.size,
      ts: nowMs,
    });
    if (wasRinging) {
      this.broadcast({
        type: 'call_invite_updated',
        callId,
        isGroupCall: this.meta?.isGroupCall ?? false,
        participantCount: this.participants.size,
        ringing: Array.from(this.ringing.values()),
      });
    }

    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    await this.ensureLoaded();
    if (typeof message !== 'string' || message.length > MAX_FRAME_BYTES) return;
    const session = ws.deserializeAttachment() as CallSessionAttachment | null;
    if (!session) return;

    let msg: Record<string, unknown>;
    try {
      msg = JSON.parse(message) as Record<string, unknown>;
    } catch {
      return;
    }

    const type = typeof msg.type === 'string' ? msg.type : '';
    const participant = this.participants.get(session.profileId);
    if (participant) {
      participant.disconnectedAt = null;
    }

    if (type === 'ping') {
      this.sendFrame(ws, PONG_FRAME);
      return;
    }

    if (type === 'call_leave' || type === 'call_end') {
      await this.removeParticipant(session.profileId, 'left');
      return;
    }

    if (type === 'call_signal' || type === 'webrtc_signal') {
      const signalType =
        typeof msg.signalType === 'string' ? msg.signalType : '';
      if (
        ![
          'call_invite',
          'call_answer',
          'call_decline',
          'call_cancel',
          'call_offer',
          'call_sdp_answer',
          'call_ice_candidate',
          'call_media_state',
        ].includes(signalType)
      ) {
        return;
      }
      const targetProfileId =
        typeof msg.targetProfileId === 'string' ? msg.targetProfileId : null;
      const frame = JSON.stringify({
        ...msg,
        type: 'call_signal',
        callId: session.callId,
        senderProfileId: session.profileId,
        ts: Date.now(),
      });
      if (targetProfileId) {
        for (const peer of this.state.getWebSockets(targetProfileId)) {
          this.sendFrame(peer, frame);
        }
      } else {
        this.broadcastExcept(ws, JSON.parse(frame) as Record<string, unknown>);
      }
      if (signalType === 'call_decline' && this.ringing.delete(session.profileId)) {
        await this.saveState();
        this.broadcast({
          type: 'call_invite_updated',
          callId: session.callId,
          isGroupCall: this.meta?.isGroupCall ?? false,
          participantCount: this.participants.size,
          ringing: Array.from(this.ringing.values()),
        });
      }
      return;
    }

    if (type === 'media_state' && participant) {
      if (typeof msg.cameraOn === 'boolean') participant.cameraOn = msg.cameraOn;
      if (typeof msg.micOn === 'boolean') participant.micOn = msg.micOn;
      await this.saveState();
      this.broadcastExcept(ws, {
        type: 'media_state',
        callId: session.callId,
        profileId: session.profileId,
        cameraOn: participant.cameraOn,
        micOn: participant.micOn,
        ts: Date.now(),
      });
      return;
    }

    if (type === 'screen_share_start') {
      if (
        this.meta?.screenShareProfileId &&
        this.meta.screenShareProfileId !== session.profileId
      ) {
        this.sendFrame(
          ws,
          JSON.stringify({
            type: 'error',
            code: 'screen_share_busy',
            message: 'Someone is already sharing their screen',
            screenShareProfileId: this.meta.screenShareProfileId,
          }),
        );
        return;
      }
      if (this.meta) this.meta.screenShareProfileId = session.profileId;
      if (participant) participant.screenSharing = true;
      await this.saveState();
      await this.syncOriginState(true);
      this.broadcast({
        type: 'screen_share_changed',
        callId: session.callId,
        screenShareProfileId: session.profileId,
        ts: Date.now(),
      });
      return;
    }

    if (type === 'screen_share_stop') {
      if (this.meta?.screenShareProfileId === session.profileId) {
        this.meta.screenShareProfileId = null;
      }
      if (participant) participant.screenSharing = false;
      await this.saveState();
      await this.syncOriginState(true);
      this.broadcast({
        type: 'screen_share_changed',
        callId: session.callId,
        screenShareProfileId: null,
        ts: Date.now(),
      });
      return;
    }

    if (type === 'transport_switch' && this.meta) {
      const next = msg.transport;
      if (next === 'p2p' || next === 'sfu' || next === 'agora') {
        this.meta.transport = next;
        await this.saveState();
        this.broadcast({
          type: 'transport_switched',
          callId: session.callId,
          transport: next,
          triggeredBy: session.profileId,
          ts: Date.now(),
        });
      }
      return;
    }

    // Targeted or broadcast WebRTC signaling relay (offer, answer, ice).
    if (type === 'webrtc_signal') {
      const targetProfileId =
        typeof msg.targetProfileId === 'string' ? msg.targetProfileId : null;
      const frame = JSON.stringify({
        ...msg,
        callId: session.callId,
        senderProfileId: session.profileId,
        ts: Date.now(),
      });
      if (targetProfileId) {
        for (const peer of this.state.getWebSockets(targetProfileId)) {
          this.sendFrame(peer, frame);
        }
      } else {
        for (const peer of this.state.getWebSockets()) {
          if (peer !== ws) this.sendFrame(peer, frame);
        }
      }
    }
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string): Promise<void> {
    await this.ensureLoaded();
    const session = ws.deserializeAttachment() as CallSessionAttachment | null;
    try {
      ws.close(code, reason);
    } catch {
      // Socket already closed.
    }
    if (!session) return;

    const remainingForProfile = this.state
      .getWebSockets(session.profileId)
      .filter((s) => s !== ws && s.readyState <= SOCKET_OPEN);
    if (remainingForProfile.length > 0) return;

    const participant = this.participants.get(session.profileId);
    if (participant) {
      participant.disconnectedAt = Date.now();
      await this.saveState();
      await this.state.storage.setAlarm(Date.now() + STALE_DISCONNECT_GRACE_MS);
    }
  }

  async alarm(): Promise<void> {
    await this.ensureLoaded();
    const nowMs = Date.now();
    let changed = false;

    for (const [pid, p] of this.participants) {
      if (p.disconnectedAt != null && nowMs - p.disconnectedAt >= STALE_DISCONNECT_GRACE_MS) {
        await this.removeParticipant(pid, 'left');
        changed = true;
      }
    }

    for (const [pid, r] of this.ringing) {
      if (nowMs - r.ringStartedAt >= RING_TIMEOUT_MS) {
        this.ringing.delete(pid);
        changed = true;
        this.broadcast({
          type: 'call_invite_updated',
          callId: this.meta?.callId ?? '',
          isGroupCall: this.meta?.isGroupCall ?? false,
          participantCount: this.participants.size,
          ringing: Array.from(this.ringing.values()),
        });
      }
    }

    if (changed) {
      await this.saveState();
    }

    if (this.participants.size === 0 && this.meta) {
      await this.endCallInternal();
      return;
    }

    let nextAlarm: number | null = null;
    for (const p of this.participants.values()) {
      if (p.disconnectedAt != null) {
        const at = p.disconnectedAt + STALE_DISCONNECT_GRACE_MS;
        if (nextAlarm == null || at < nextAlarm) nextAlarm = at;
      }
    }
    for (const r of this.ringing.values()) {
      const at = r.ringStartedAt + RING_TIMEOUT_MS;
      if (nextAlarm == null || at < nextAlarm) nextAlarm = at;
    }
    if (nextAlarm != null) {
      await this.state.storage.setAlarm(Math.max(nextAlarm, nowMs + 1000));
    }
  }

  private async removeParticipant(profileId: string, state: 'left' | 'declined'): Promise<void> {
    const existed = this.participants.delete(profileId);
    if (!existed) return;
    const nowSec = Math.floor(Date.now() / 1000);
    if (this.meta?.screenShareProfileId === profileId) {
      this.meta.screenShareProfileId = null;
      this.broadcast({
        type: 'screen_share_changed',
        callId: this.meta.callId,
        screenShareProfileId: null,
        ts: Date.now(),
      });
    }
    await this.syncParticipantRow(profileId, state, nowSec);
    if (this.participants.size < 2) {
      await this.endCallInternal();
      return;
    }
    await this.saveState();
    await this.syncOriginState(true);
    this.broadcast({
      type: 'participant_left',
      callId: this.meta?.callId ?? '',
      profileId,
      participantCount: this.participants.size,
      ts: Date.now(),
    });
  }

  private async endCallInternal(): Promise<void> {
    const meta = this.meta;
    if (!meta) return;
    this.participants.clear();
    this.ringing.clear();
    this.meta = null;
    await this.saveState();

    await this.db
      .prepare('DELETE FROM calls WHERE id = ?')
      .bind(meta.callId)
      .run();

    await this.clearOriginState(meta);
    this.broadcast({
      type: 'call_ended',
      callId: meta.callId,
      ts: Date.now(),
    });
  }

  private async syncParticipantRow(
    profileId: string,
    state: 'joined' | 'left' | 'declined',
    nowSec: number,
  ): Promise<void> {
    if (!this.meta) return;
    try {
      await this.db
        .prepare(
          `INSERT INTO call_participants (call_id, profile_id, state, joined_at, left_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?)
           ON CONFLICT(call_id, profile_id) DO UPDATE SET
             state = excluded.state,
             joined_at = COALESCE(call_participants.joined_at, excluded.joined_at),
             left_at = excluded.left_at,
             updated_at = excluded.updated_at`,
        )
        .bind(
          this.meta.callId,
          profileId,
          state,
          state === 'joined' ? nowSec : null,
          state === 'joined' ? null : nowSec,
          nowSec,
        )
        .run();
    } catch {
      // Best effort persistence.
    }
  }

  private async syncOriginState(active: boolean): Promise<void> {
    const meta = this.meta;
    if (!meta) return;
    const count = active ? this.participants.size : 0;
    const isGroupFlag = meta.isGroupCall ? 1 : 0;
    try {
      if (meta.originType === 'group') {
        await this.db.batch([
          this.db
            .prepare(
              `UPDATE groups SET
                 active_call_id = ?,
                 active_call_mode = ?,
                 active_call_is_group = ?,
                 active_call_participant_count = ?,
                 active_call_started_at = ?
               WHERE id = ?`,
            )
            .bind(
              active ? meta.callId : null,
              active ? meta.mode : null,
              active ? isGroupFlag : 0,
              count,
              active ? meta.startedAt : null,
              meta.originChatId,
            ),
          this.db
            .prepare(
              `UPDATE group_user_state SET
                 active_call_id = ?,
                 active_call_mode = ?,
                 active_call_is_group = ?,
                 active_call_participant_count = ?,
                 active_call_started_at = ?
               WHERE group_id = ?`,
            )
            .bind(
              active ? meta.callId : null,
              active ? meta.mode : null,
              active ? isGroupFlag : 0,
              count,
              active ? meta.startedAt : null,
              meta.originChatId,
            ),
          this.db
            .prepare(
              `UPDATE calls SET is_group_call = ?, participant_count = ?, transport = ?, screen_share_profile_id = ? WHERE id = ?`,
            )
            .bind(isGroupFlag, count, meta.transport, meta.screenShareProfileId, meta.callId),
        ]);
      } else {
        await this.db.batch([
          this.db
            .prepare(
              `UPDATE chats SET
                 active_call_id = ?,
                 active_call_mode = ?,
                 active_call_is_group = ?,
                 active_call_participant_count = ?,
                 active_call_started_at = ?
               WHERE id = ?`,
            )
            .bind(
              active ? meta.callId : null,
              active ? meta.mode : null,
              active ? isGroupFlag : 0,
              count,
              active ? meta.startedAt : null,
              meta.originChatId,
            ),
          this.db
            .prepare(
              `UPDATE chat_user_state SET
                 active_call_id = ?,
                 active_call_mode = ?,
                 active_call_is_group = ?,
                 active_call_participant_count = ?,
                 active_call_started_at = ?
               WHERE chat_id = ?`,
            )
            .bind(
              active ? meta.callId : null,
              active ? meta.mode : null,
              active ? isGroupFlag : 0,
              count,
              active ? meta.startedAt : null,
              meta.originChatId,
            ),
          this.db
            .prepare(
              `UPDATE calls SET is_group_call = ?, participant_count = ?, transport = ?, screen_share_profile_id = ? WHERE id = ?`,
            )
            .bind(isGroupFlag, count, meta.transport, meta.screenShareProfileId, meta.callId),
        ]);
      }

      const event = {
        type: 'call_state_changed' as const,
        chatId: meta.originChatId,
        isGroup: meta.originType === 'group',
        activeCallId: active ? meta.callId : null,
        activeCallMode: active ? meta.mode : null,
        activeCallIsGroup: active ? meta.isGroupCall : false,
        activeCallParticipantCount: count,
        activeCallStartedAt: active ? meta.startedAt : null,
        screenShareProfileId: active ? meta.screenShareProfileId : null,
      };
      const userIds = await this.findOriginUserIds(meta);
      await this.realtime.notifyInboxes(userIds, () => [event]);
    } catch {
      // Best effort sync.
    }
  }

  private async clearOriginState(meta: CallRoomMeta): Promise<void> {
    try {
      if (meta.originType === 'group') {
        await this.db.batch([
          this.db
            .prepare(
              `UPDATE groups SET
                 active_call_id = NULL,
                 active_call_mode = NULL,
                 active_call_is_group = 0,
                 active_call_participant_count = 0,
                 active_call_started_at = NULL
               WHERE id = ? AND active_call_id = ?`,
            )
            .bind(meta.originChatId, meta.callId),
          this.db
            .prepare(
              `UPDATE group_user_state SET
                 active_call_id = NULL,
                 active_call_mode = NULL,
                 active_call_is_group = 0,
                 active_call_participant_count = 0,
                 active_call_started_at = NULL
               WHERE group_id = ? AND active_call_id = ?`,
            )
            .bind(meta.originChatId, meta.callId),
        ]);
      } else {
        await this.db.batch([
          this.db
            .prepare(
              `UPDATE chats SET
                 active_call_id = NULL,
                 active_call_mode = NULL,
                 active_call_is_group = 0,
                 active_call_participant_count = 0,
                 active_call_started_at = NULL
               WHERE id = ? AND active_call_id = ?`,
            )
            .bind(meta.originChatId, meta.callId),
          this.db
            .prepare(
              `UPDATE chat_user_state SET
                 active_call_id = NULL,
                 active_call_mode = NULL,
                 active_call_is_group = 0,
                 active_call_participant_count = 0,
                 active_call_started_at = NULL
               WHERE chat_id = ? AND active_call_id = ?`,
            )
            .bind(meta.originChatId, meta.callId),
        ]);
      }
      const userIds = await this.findOriginUserIds(meta);
      await this.realtime.notifyInboxes(userIds, () => [
        {
          type: 'call_state_changed' as const,
          chatId: meta.originChatId,
          isGroup: meta.originType === 'group',
          activeCallId: null,
          activeCallMode: null,
          activeCallIsGroup: false,
          activeCallParticipantCount: 0,
          activeCallStartedAt: null,
          screenShareProfileId: null,
        },
      ]);
    } catch {
      // Best effort cleanup.
    }
  }

  private async findOriginUserIds(meta: CallRoomMeta): Promise<string[]> {
    try {
      if (meta.originType === 'group') {
        const res = await this.db
          .prepare(
            `SELECT DISTINCT up.user_id FROM group_members gm
             JOIN user_profiles up ON up.id = gm.profile_id
             WHERE gm.group_id = ? AND gm.status = 'active'`,
          )
          .bind(meta.originChatId)
          .all<{ user_id: string }>();
        return (res.results ?? []).map((r) => r.user_id);
      }
      const res = await this.db
        .prepare(
          `SELECT up.user_id FROM chats c
           JOIN user_profiles up ON up.id = c.profile_a_id OR up.id = c.profile_b_id
           WHERE c.id = ?`,
        )
        .bind(meta.originChatId)
        .all<{ user_id: string }>();
      return (res.results ?? []).map((r) => r.user_id);
    } catch {
      return [];
    }
  }

  private buildSnapshot(): Record<string, unknown> {
    const ordered = Array.from(this.participants.values()).sort(
      (a, b) => a.joinedAt - b.joinedAt,
    );
    return {
      callId: this.meta?.callId ?? null,
      originChatId: this.meta?.originChatId ?? null,
      originType: this.meta?.originType ?? null,
      mode: this.meta?.mode ?? 'audio',
      isGroupCall: this.meta?.isGroupCall ?? false,
      transport: this.meta?.transport ?? 'p2p',
      screenShareProfileId: this.meta?.screenShareProfileId ?? null,
      startedAt: this.meta?.startedAt ?? null,
      participantCount: ordered.length,
      participants: ordered,
      ringing: Array.from(this.ringing.values()),
    };
  }

  private sendFrame(ws: WebSocket, frame: string): void {
    if (ws.readyState > SOCKET_OPEN) return;
    try {
      ws.send(frame);
    } catch {
      // Ignore send failure on closing socket.
    }
  }

  private broadcast(payload: Record<string, unknown>): void {
    const frame = JSON.stringify(payload);
    for (const ws of this.state.getWebSockets()) {
      this.sendFrame(ws, frame);
    }
  }

  private broadcastExcept(exclude: WebSocket, payload: Record<string, unknown>): void {
    const frame = JSON.stringify(payload);
    for (const ws of this.state.getWebSockets()) {
      if (ws !== exclude) this.sendFrame(ws, frame);
    }
  }
}
