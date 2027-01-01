import { Router, type IRequest } from 'itty-router';
import { AppError, isAppError } from '../../core/app-error.js';
import { createSqlDatabase } from '../../core/db.js';
import {
  filterByVaultVisibility,
  getSessionVaultVisibility,
} from '../key-vault/session-vault-visibility.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { isActiveV2Device, resolveRequestDevice } from '../../middleware/device.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import {
  addGroupMembersSchema,
  createGroupSchema,
  groupMessageEditSchema,
  groupMessageSchema,
  groupReactionSchema,
  publishGroupEpochSchema,
  updateGroupSchema,
  updateGroupSettingsSchema,
  updateGroupUserStateSchema,
  updateMemberRoleSchema,
  updateMemberStatusSchema,
  updateNicknamePermissionSchema,
  updateNicknameSchema,
} from './groups.dto.js';
import type { GroupsService } from './groups.service.js';

type GetGroupsService = (request: Request, env: Env) => GroupsService;

const requireAuth = (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env);

function handleErr(error: unknown): Response {
  if (isAppError(error)) return appErrorToResponse(error);
  throw error;
}

export function createGroupsRouter(getGroupsService: GetGroupsService) {
  const router = Router({ base: '/api/groups' });

  router.get('/suggested', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const url = new URL(req.url);
      const q = url.searchParams.get('q') ?? '';
      const profiles = await getGroupsService(req, env).suggestProfiles(authReq.profileId, q);
      return jsonResponse({ profiles });
    } catch (error) {
      return handleErr(error);
    }
  });

  router.get('/invite/:code', async (req: IRequest, env: Env) => {
    try {
      const code = req.params?.code ?? '';
      const viewerProfileId = req.headers.get('X-Profile-Id')?.trim() || null;
      const preview = await getGroupsService(req, env).getInvitePreview(code, viewerProfileId);
      return jsonResponse(preview);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.post('/invite/:code/join', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const code = req.params?.code ?? '';
      const result = await getGroupsService(req, env).joinByInvite(code, authReq.profileId);
      return jsonResponse(result, result.status === 'active' ? 200 : 202);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.get('/', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const groups = await getGroupsService(req, env).listGroups(authReq.profileId);
      return jsonResponse({ groups });
    } catch (error) {
      return handleErr(error);
    }
  });

  router.post('/', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = createGroupSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const group = await getGroupsService(req, env).createGroup({
        ownerProfileId: authReq.profileId,
        input: parsed.data,
      });
      return jsonResponse(group, 201);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.get('/:id', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const group = await getGroupsService(req, env).getGroupDetail(
        req.params?.id ?? '',
        authReq.profileId,
      );
      return jsonResponse(group);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.patch('/:id', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = updateGroupSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const group = await getGroupsService(req, env).updateGroup(
        req.params?.id ?? '',
        authReq.profileId,
        parsed.data,
      );
      return jsonResponse(group);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.patch('/:id/settings', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = updateGroupSettingsSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const result = await getGroupsService(req, env).updateSettings(
        req.params?.id ?? '',
        authReq.profileId,
        parsed.data,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.post('/:id/invite/reset', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const result = await getGroupsService(req, env).resetInviteLink(
        req.params?.id ?? '',
        authReq.profileId,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.patch('/:id/state', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = updateGroupUserStateSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const state = await getGroupsService(req, env).updateUserState(
        req.params?.id ?? '',
        authReq.profileId,
        parsed.data,
      );
      return jsonResponse(state);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.post('/:id/members', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = addGroupMembersSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const result = await getGroupsService(req, env).addMembers(
        req.params?.id ?? '',
        authReq.profileId,
        parsed.data.profileIds,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.delete('/:id/members/:profileId', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const url = new URL(req.url);
      const ban = url.searchParams.get('ban') === 'true';
      const result = await getGroupsService(req, env).removeOrLeaveMember(
        req.params?.id ?? '',
        authReq.profileId,
        req.params?.profileId ?? '',
        ban,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.patch('/:id/members/:profileId/role', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = updateMemberRoleSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const result = await getGroupsService(req, env).updateMemberRole(
        req.params?.id ?? '',
        authReq.profileId,
        req.params?.profileId ?? '',
        parsed.data.role,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.patch('/:id/members/:profileId/status', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = updateMemberStatusSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const result = await getGroupsService(req, env).updateMemberStatus(
        req.params?.id ?? '',
        authReq.profileId,
        req.params?.profileId ?? '',
        parsed.data.status,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.patch('/:id/members/:profileId/nickname', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = updateNicknameSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const result = await getGroupsService(req, env).updateNickname(
        req.params?.id ?? '',
        authReq.profileId,
        req.params?.profileId ?? '',
        parsed.data.nickname,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.patch('/:id/nicknames/permission', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = updateNicknamePermissionSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const result = await getGroupsService(req, env).updateNicknamePermission(
        req.params?.id ?? '',
        authReq.profileId,
        parsed.data.nicknameEditOpen,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.get('/:id/keys/devices', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const result = await getGroupsService(req, env).listDeviceKeys(
        req.params?.id ?? '',
        authReq.profileId,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.get('/:id/keys/epochs', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const result = await getGroupsService(req, env).listKeyEpochs(
        req.params?.id ?? '',
        authReq.profileId,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.post('/:id/keys/epochs', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = publishGroupEpochSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const device = await resolveRequestDevice(req as unknown as Request, env, authReq.user.sub);
      if (!isActiveV2Device(device)) {
        throw new AppError('DEVICE_REQUIRED', 'Device registration required', 403);
      }
      const result = await getGroupsService(req, env).publishEpoch({
        rawGroupId: req.params?.id ?? '',
        profileId: authReq.profileId,
        senderDeviceId: device.id,
        epoch: parsed.data.epoch,
        vaultId: parsed.data.vaultId ?? null,
        envelopes: parsed.data.envelopes,
      });
      return jsonResponse(result, 201);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.get('/:id/keys/envelopes', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const device = await resolveRequestDevice(req as unknown as Request, env, authReq.user.sub);
      if (!isActiveV2Device(device)) {
        throw new AppError('DEVICE_REQUIRED', 'Device registration required', 403);
      }
      const url = new URL(req.url);
      const epochParam = url.searchParams.get('epoch');
      const epoch = epochParam ? Number.parseInt(epochParam, 10) : null;
      const result = await getGroupsService(req, env).listEnvelopes(
        req.params?.id ?? '',
        authReq.profileId,
        authReq.user.sub,
        device.id,
        Number.isFinite(epoch) ? epoch : null,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.get('/:id/messages', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const url = new URL(req.url);
      const limit = Math.min(Math.max(Number.parseInt(url.searchParams.get('limit') ?? '50', 10) || 50, 1), 100);
      const before = url.searchParams.get('before');
      const groupId = req.params?.id ?? '';
      const messages = await getGroupsService(req, env).listMessages(
        groupId,
        authReq.profileId,
        limit,
        before,
      );
      const db = createSqlDatabase(env);
      const visibility = await getSessionVaultVisibility(
        db,
        authReq.user.sub,
        authReq.user.jti,
      );
      const filtered = filterByVaultVisibility(
        messages as unknown as Array<Record<string, unknown>>,
        visibility.lockedVaultIds,
      );
      let hiddenReason = filtered.hiddenReason;
      if (!hiddenReason && visibility.lockedVaultIds.length > 0) {
        const older = await db
          .prepare(
            `SELECT 1 AS ok FROM group_messages
             WHERE group_id = ?
               AND vault_id IN (${visibility.lockedVaultIds.map(() => '?').join(', ')})
             LIMIT 1`,
          )
          .bind(groupId, ...visibility.lockedVaultIds)
          .first<{ ok: number }>();
        if (older) hiddenReason = 'locked_key_vault';
      }
      return jsonResponse({ messages: filtered.items, hiddenReason });
    } catch (error) {
      return handleErr(error);
    }
  });

  router.post('/:id/messages', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = groupMessageSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const device = await resolveRequestDevice(req as unknown as Request, env, authReq.user.sub);
      const msg = await getGroupsService(req, env).sendMessage({
        rawGroupId: req.params?.id ?? '',
        profileId: authReq.profileId,
        deviceId: isActiveV2Device(device) ? device.id : null,
        input: parsed.data,
      });
      return jsonResponse(msg, 201);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.patch('/:id/messages/:messageId', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = groupMessageEditSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const msg = await getGroupsService(req, env).editMessage(
        req.params?.id ?? '',
        req.params?.messageId ?? '',
        authReq.profileId,
        parsed.data,
      );
      return jsonResponse(msg);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.delete('/:id/messages/:messageId', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const result = await getGroupsService(req, env).deleteMessage(
        req.params?.id ?? '',
        req.params?.messageId ?? '',
        authReq.profileId,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.post('/:id/messages/:messageId/reaction', requireAuth, async (req: IRequest, env: Env) => {
    const authReq = req as unknown as AuthenticatedRequest;
    const raw = await readJsonBody(req);
    if (!raw.ok) return raw.response;
    const parsed = groupReactionSchema.safeParse(raw.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const result = await getGroupsService(req, env).toggleReaction(
        req.params?.id ?? '',
        req.params?.messageId ?? '',
        authReq.profileId,
        parsed.data.emoji,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.post('/:id/read', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const result = await getGroupsService(req, env).markRead(
        req.params?.id ?? '',
        authReq.profileId,
      );
      return jsonResponse(result);
    } catch (error) {
      return handleErr(error);
    }
  });

  router.post('/:id/avatar', requireAuth, async (req: IRequest, env: Env) => {
    try {
      const authReq = req as unknown as AuthenticatedRequest;
      const rawGroupId = req.params?.id ?? '';
      const bytes = new Uint8Array(await (req as unknown as Request).arrayBuffer());
      if (bytes.byteLength === 0 || bytes.byteLength > 2 * 1024 * 1024) {
        return jsonResponse({ error: 'Invalid image size' }, 400);
      }
      const service = getGroupsService(req, env);
      const group = await service.getGroupDetail(rawGroupId, authReq.profileId);
      const ts = Date.now();
      const contentType = (req as unknown as Request).headers.get('Content-Type') || 'image/webp';
      const ext = contentType.includes('png') ? 'png' : contentType.includes('jpeg') ? 'jpg' : 'webp';
      const r2Key = `avatars/group-${group.id}/${ts}.${ext}`;
      await env.MEDIA.put(r2Key, bytes, { httpMetadata: { contentType } });
      const origin = new URL(req.url).origin;
      const avatarUrl = `${origin}/api/profiles/media/${r2Key}?v=${ts}`;
      const updated = await service.updateGroup(rawGroupId, authReq.profileId, { avatarUrl });
      return jsonResponse(updated);
    } catch (error) {
      return handleErr(error);
    }
  });

  return router;
}
