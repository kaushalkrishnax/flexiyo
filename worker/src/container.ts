import { AesGcmPepperCipherAdapter } from './adapters/aes-gcm-pepper-cipher.adapter.js';
import { BrevoMailAdapter } from './adapters/brevo-mail.adapter.js';
import { CloudflareTurnAdapter } from './adapters/cloudflare-turn.adapter.js';
import { DurableObjectRealtimeAdapter } from './adapters/durable-object.adapter.js';
import { FcmWebPushAdapter } from './adapters/fcm-web-push.adapter.js';
import { GithubReleasesAdapter } from './adapters/github-releases.adapter.js';
import { R2PresignAdapter } from './adapters/r2-presign.adapter.js';
import { R2StorageAdapter } from './adapters/r2-storage.adapter.js';
import { WorkersAiModerationAdapter } from './adapters/workers-ai.adapter.js';
import { SystemClock, type Clock } from './core/clock.js';
import { buildConfig, type AppConfig } from './core/config.js';
import { createSqlDatabase, type SqlDatabase } from './core/db.js';
import { AccountsService, AccountsTursoRepository } from './modules/accounts/index.js';
import { AccountResetService, AccountResetTursoRepository } from './modules/account-reset/index.js';
import { AuthService, AuthTursoRepository } from './modules/auth/index.js';
import { CallsService, CallsTursoRepository } from './modules/calls/index.js';
import { ChatsService, ChatsTursoRepository } from './modules/chats/index.js';
import { DataExportService, DataExportTursoRepository } from './modules/data-export/index.js';
import { DevicesService, DevicesTursoRepository } from './modules/devices/index.js';
import { FlicksService, FlicksTursoRepository } from './modules/flicks/index.js';
import { GroupsService, GroupsTursoRepository } from './modules/groups/index.js';
import { InboxService, InboxTursoRepository } from './modules/inbox/index.js';
import { KeyVaultService, KeyVaultTursoRepository } from './modules/key-vault/index.js';
import { KeysService, KeysTursoRepository } from './modules/keys/index.js';
import { LimitsService, LimitsTursoRepository } from './modules/limits/index.js';
import { MaintenanceService, MaintenanceTursoRepository } from './modules/maintenance/index.js';
import { MediaService, MediaTursoRepository } from './modules/media/index.js';
import { MessagesService, MessagesTursoRepository } from './modules/messages/index.js';
import { NotesService, NotesTursoRepository } from './modules/notes/index.js';
import { NotificationsService, NotificationsTursoRepository } from './modules/notifications/index.js';
import { P2pService, P2pTursoRepository } from './modules/p2p/index.js';
import { PairingService, PairingTursoRepository } from './modules/pairing/index.js';
import { ProfilesService, ProfilesTursoRepository } from './modules/profiles/index.js';
import { PushService, PushTursoRepository } from './modules/push/index.js';
import { ReportsService, ReportsTursoRepository } from './modules/reports/index.js';
import { RequestsService, RequestsTursoRepository } from './modules/requests/index.js';
import { StickersService, StickersTursoRepository } from './modules/stickers/index.js';
import { UpdateService } from './modules/update/index.js';
import { UsersService, UsersTursoRepository } from './modules/users/index.js';
import type { Env } from './types.js';

const REQUEST_CONTAINER_KEY = '_appContainer';

export interface AppContainer {
  readonly config: AppConfig;
  readonly clock: Clock;
  readonly db: SqlDatabase;
  readonly limitsService: LimitsService;
  readonly pushService: PushService;
  readonly authService: AuthService;
  readonly usersService: UsersService;
  readonly accountsService: AccountsService;
  readonly profilesService: ProfilesService;
  readonly reportsService: ReportsService;
  readonly requestsService: RequestsService;
  readonly chatsService: ChatsService;
  readonly groupsService: GroupsService;
  readonly messagesService: MessagesService;
  readonly keysService: KeysService;
  readonly keyVaultService: KeyVaultService;
  readonly dataExportService: DataExportService;
  readonly accountResetService: AccountResetService;
  readonly devicesService: DevicesService;
  readonly pairingService: PairingService;
  readonly mediaService: MediaService;
  readonly stickersService: StickersService;
  readonly notesService: NotesService;
  readonly notificationsService: NotificationsService;
  readonly inboxService: InboxService;
  readonly flicksService: FlicksService;
  readonly p2pService: P2pService;
  readonly callsService: CallsService;
  readonly updateService: UpdateService;
  readonly maintenanceService: MaintenanceService;
}

export function createAppContainer(env: Env, _ctx?: ExecutionContext): AppContainer {
  const config = buildConfig(env);
  const clock = new SystemClock();
  const db = createSqlDatabase(env);

  const storage = new R2StorageAdapter(env.MEDIA);
  const exportStorage = new R2StorageAdapter(env.EXPORT_BUCKET ?? env.MEDIA);
  const presign = new R2PresignAdapter({
    accountId: config.r2AccountId,
    bucketName: config.exportBucketName,
    accessKeyId: config.r2AccessKeyId,
    secretAccessKey: config.r2SecretAccessKey,
    nowSeconds: () => clock.nowSeconds(),
  });
  const mail = new BrevoMailAdapter({
    apiKey: config.brevoApiKey,
    senderEmail: config.brevoSenderEmail,
    senderName: config.brevoSenderName,
  });
  const realtime = new DurableObjectRealtimeAdapter(env.CHAT_ROOM);
  const pushAdapter = new FcmWebPushAdapter({
    fcmServiceAccount: config.fcmServiceAccount,
    vapidPublicKey: config.vapidPublicKey,
    vapidPrivateKey: config.vapidPrivateKey,
    vapidSubject: config.vapidSubject,
  });
  const aiModeration = new WorkersAiModerationAdapter(env.AI);
  const turnAdapter = new CloudflareTurnAdapter(
    config.cloudflareTurnKeyId,
    config.cloudflareTurnApiToken,
  );
  const releasesAdapter = new GithubReleasesAdapter(config.githubToken);

  const limitsRepo = new LimitsTursoRepository(db);
  const limitsService = new LimitsService(limitsRepo, clock);

  const pushRepo = new PushTursoRepository(db);
  const pushService = new PushService(pushRepo, pushAdapter, config, clock);

  const devicesRepo = new DevicesTursoRepository(db);
  const devicesService = new DevicesService(devicesRepo, realtime, clock);

  const disconnectDevicesInRooms = async (userId: string, deviceIds: number[]): Promise<void> => {
    if (deviceIds.length === 0) return;
    const roomIds = await devicesRepo.findRoomIdsForUser(userId);
    if (roomIds.length === 0) return;
    await Promise.all(
      roomIds.flatMap((roomId) =>
        deviceIds.map((deviceId) =>
          realtime.disconnectDevice(roomId, userId, deviceId).catch(() => {}),
        ),
      ),
    );
  };

  const keyVaultRepo = new KeyVaultTursoRepository(db);

  const authService = new AuthService(
    new AuthTursoRepository(db),
    {
      createSession: async (params) => {
        await devicesRepo.createSession({
          userId: params.userId,
          jti: params.jti,
          sessionDeviceHash: params.sessionDeviceHash,
          isPaired: params.isPaired,
          nowSec: clock.nowSeconds(),
        });
      },
      enforceSingleSessionOnLogin: async (params) => {
        const trimmedHash = params.sessionDeviceHash?.trim();
        const hash = trimmedHash || `legacy:${params.newJti}`;
        const nowSec = clock.nowSeconds();
        const vault = await keyVaultRepo.getVault(params.userId);
        const serverRecoveryOn =
          !vault ||
          Boolean(vault.serverRecoveryEnabled && vault.recoveryBlob && vault.perUserPepperEnc);

        if (trimmedHash) {
          const staleIds = await devicesRepo.listActiveDeviceIds(params.userId, trimmedHash);
          await devicesRepo.revokeMatchingSessions(
            params.userId,
            { sessionDeviceHash: trimmedHash },
            nowSec,
          );
          if (staleIds.length > 0) {
            await disconnectDevicesInRooms(params.userId, staleIds);
          }
        }

        if (!serverRecoveryOn) {
          const priorIds = await devicesRepo.listActiveDeviceIds(params.userId);
          await devicesRepo.revokeMatchingSessions(
            params.userId,
            { excludeJti: params.newJti },
            nowSec,
          );
          if (priorIds.length > 0) {
            await disconnectDevicesInRooms(params.userId, priorIds);
          }
        }

        await devicesRepo.createSession({
          userId: params.userId,
          jti: params.newJti,
          sessionDeviceHash: hash,
          nowSec,
        });
      },
      revokeAllSessionsForUser: async (userId) => {
        await devicesRepo.revokeMatchingSessions(userId, {}, clock.nowSeconds());
      },
    },
    mail,
    config,
    clock,
  );

  const pepperCipher = new AesGcmPepperCipherAdapter({
    currentKeyBase64Url: config.serverKekCurrent,
    currentVersion: config.serverKekVersion,
    previousKeyBase64Url: config.serverKekPrevious,
    previousVersion: config.serverKekPreviousVersion,
  });
  const keyVaultService = new KeyVaultService(keyVaultRepo, pepperCipher, mail, realtime, clock);
  const usersService = new UsersService(new UsersTursoRepository(db));
  const accountsService = new AccountsService(
    new AccountsTursoRepository(db),
    authService,
    mail,
    clock,
    async (userId) => {
      await keyVaultService.markRecoveryNeedsRewrap(userId);
    },
    config.jwtSecret,
  );

  const profilesService = new ProfilesService(
    new ProfilesTursoRepository(db),
    limitsService,
    aiModeration,
    storage,
    realtime,
    {
      // Capture active device IDs before revoking sessions so sockets actually disconnect.
      revokeAndDisconnectAllSessions: async (userId) => {
        const activeDeviceIds = await devicesRepo.listActiveDeviceIds(userId);
        await devicesRepo.revokeMatchingSessions(userId, {}, clock.nowSeconds());
        await disconnectDevicesInRooms(userId, activeDeviceIds);
      },
    },
    pushService,
    config,
    clock,
  );

  const reportsService = new ReportsService(new ReportsTursoRepository(db), clock);
  const requestsService = new RequestsService(
    new RequestsTursoRepository(db),
    realtime,
    pushService,
    clock,
  );
  const chatsService = new ChatsService(new ChatsTursoRepository(db), realtime, pushService, clock);
  const groupsService = new GroupsService(
    new GroupsTursoRepository(db),
    config,
    env,
    clock,
  );
  const notificationsService = new NotificationsService(
    new NotificationsTursoRepository(db),
    clock,
    pushService,
  );
  const notesService = new NotesService(new NotesTursoRepository(db), clock, notificationsService);
  const inboxService = new InboxService(
    new InboxTursoRepository(db),
    chatsService,
    groupsService,
    notesService,
    clock,
  );
  const messagesService = new MessagesService(
    new MessagesTursoRepository(db),
    realtime,
    pushService,
    clock,
  );
  const keysService = new KeysService(new KeysTursoRepository(db), clock);
  const dataExportService = new DataExportService(
    new DataExportTursoRepository(db),
    storage,
    exportStorage,
    mail,
    presign,
    config,
    clock,
  );
  const accountResetService = new AccountResetService(
    new AccountResetTursoRepository(db),
    storage,
    config,
    clock,
  );
  const pairingService = new PairingService(
    new PairingTursoRepository(db),
    {
      createSession: async (params) => {
        await devicesRepo.createSession({
          ...params,
          nowSec: clock.nowSeconds(),
        });
      },
    },
    storage,
    config,
    clock,
  );
  const mediaService = new MediaService(
    new MediaTursoRepository(db),
    limitsService,
    storage,
    config,
    clock,
  );
  const stickersService = new StickersService(
    new StickersTursoRepository(db),
    limitsService,
    aiModeration,
    storage,
    config,
    clock,
  );
  const flicksService = new FlicksService(
    new FlicksTursoRepository(db),
    storage,
    clock,
    notificationsService,
  );
  const p2pService = new P2pService(new P2pTursoRepository(db), realtime, pushService, clock);
  const callsService = new CallsService(
    new CallsTursoRepository(db),
    turnAdapter,
    realtime,
    pushService,
    clock,
  );
  const updateService = new UpdateService(releasesAdapter, config);
  const maintenanceService = new MaintenanceService(
    new MaintenanceTursoRepository(db),
    storage,
    clock,
  );

  return {
    config,
    clock,
    db,
    limitsService,
    pushService,
    authService,
    usersService,
    accountsService,
    profilesService,
    reportsService,
    requestsService,
    chatsService,
    groupsService,
    messagesService,
    keysService,
    keyVaultService,
    dataExportService,
    accountResetService,
    devicesService,
    pairingService,
    mediaService,
    stickersService,
    notesService,
    notificationsService,
    inboxService,
    flicksService,
    p2pService,
    callsService,
    updateService,
    maintenanceService,
  };
}

export function attachRequestContainer(request: Request, container: AppContainer): void {
  (request as unknown as Record<string, unknown>)[REQUEST_CONTAINER_KEY] = container;
}

export function getRequestContainer(request: Request, env: Env): AppContainer {
  const record = request as unknown as Record<string, unknown>;
  const existing = record[REQUEST_CONTAINER_KEY] as AppContainer | undefined;
  if (existing) return existing;
  const created = createAppContainer(env);
  record[REQUEST_CONTAINER_KEY] = created;
  return created;
}
