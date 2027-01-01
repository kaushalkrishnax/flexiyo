# Architecture

## System Components

```
┌─────────────────────────────────────────────────────────────────┐
│                     Flutter Application                          │
│  ┌──────────┐  ┌──────────┐  ┌───────────┐  ┌───────────────┐ │
│  │  Screens  │  │ Riverpod │  │ Repos /   │  │ Conversation Crypto │ │
│  │  (UI)     │◄─│ Providers│◄─│ Services  │  │ Service       │ │
│  └──────────┘  └──────────┘  └─────┬─────┘  └───────┬───────┘ │
│                                     │                 │          │
│                              ┌──────▼──────┐  ┌──────▼──────┐  │
│                              │  API Service │  │ ConversationKeyStore  │  │
│                              │  (Dio/HTTP)  │  │ (sqflite +  │  │
│                              └──────┬───────┘  │  sec.storage)│ │
│                              ┌──────▼───────┐  └─────────────┘  │
│                              │SocketService │                    │
│                              │(WebSocket)   │                    │
│                              └──────┬───────┘                   │
└─────────────────────────────────────┼───────────────────────────┘
                                      │ HTTPS + WSS
                                      │
┌─────────────────────────────────────▼───────────────────────────┐
│                    Cloudflare Worker                              │
│  ┌────────────┐  ┌──────────────┐  ┌─────────────────────────┐  │
│  │  itty-     │  │  Middleware  │  │   Route Handlers        │  │
│  │  router    │─►│  auth/cors/  │─►│  auth / users /         │  │
│  │            │  │  rateLimit   │  │  accounts / profiles    │  │
│  └────────────┘  └──────────────┘  │  requests / chats /     │  │
│                                     │  messages / devices     │  │
│  ┌────────────────────────────────┐│  └──────────┬────────────┘  │
│  │   Durable Object: ChatRoom      ││                       │  │
│  │   (per-conversation WebSocket   ││                       │  │
│  │    hub for real-time delivery) ││                       │  │
│  └────────────────────────────────┘│                       │  │
│                                     │   Cloudflare Turso       │  │
│                                     │   (libSQL)               │  │
│                                     │  tables: users,          │  │
│                                     │  user_profiles,          │  │
│                                     │  followers,              │  │
│                                     │  pending_requests,       │  │
│                                     │  chats,                  │  │
│                                     │  chat_user_state,        │  │
│                                     │  messages,               │  │
│                                     │  message_reactions,      │  │
│                                     │  media,                  │  │
│                                     │  media_views,            │  │
│                                     │  chat_key_epochs,        │  │
│                                     │  chat_key_envelopes,     │  │
│                                     │  group_key_envelopes,    │  │
│                                     │  user_sessions,          │  │
│                                     │  device_profile_mounts,  │  │
│                                     │  pairing_tokens,         │  │
│                                     │  push_tokens,            │  │
│                                     │  sticker_cutouts,        │  │
│                                     │  user_limits,            │  │
│                                     │  token_revocations,      │  │
│                                     │  worker_meta             │  │
                                     │                       │  │
└─────────────────────────────────────────────────────────────────┘
```

## Data Flow: Sending a Conversation-Key (v2) Message

```
Sender device                   Worker (ChatRoom DO)          Recipient device
    │                             │                              │
    │ 1. Ensure current epoch     │                              │
    │    (unwrap key envelope)    │                              │
    │    Encrypt once with        │                              │
    │    XChaCha20-Poly1305       │                              │
    │    AAD = conversation/message/epoch                         │
    │                             │                              │
    │ 2. WSS send_message         │                              │
    │    {requestId, id,          │                              │
    │     encryptionVersion: 2,   │                              │
    │     ciphertext, nonce,      │                              │
    │     authTag, keyEpoch}      │                              │
    │────────────────────────────►│                              │
    │                             │ 3. Validate auth/device/     │
    │                             │    membership/epoch/rotation │
    │                             │    Idempotent retry check   │
    │                             │ 4. Persist ONE message row │
    │                             │    to Turso (libSQL); no   │
    │                             │    per-device rows         │
    │                             │ 5. Broadcast the SAME      │
    │                             │    ciphertext to authorized │
    │                             │    v2 devices               │
    │◄──────── 6. ack {ok,id}     │─────────────────────────────►│
    │  (only after Turso persist) │    {type: new_message,       │
    │                             │     ciphertext, nonce, ...}  │
    │                             │                              │
    │ 7. Mark optimistic message │              8. Receive event│
    │    sent                     │                 Resolve epoch│
    │                             │                 key, decrypt │
    │                             │                 Display      │
```

The Worker never sees plaintext or conversation keys. It stores and forwards
the ciphertext verbatim; each user obtains the conversation key from its
`chat_key_envelopes` row after unlocking the matching Key Vault. A message is marked sent only after the server
`ack`; retries reuse the same message `id` and are idempotent.

---

## Real-Time Delivery: Durable Objects

Each conversation has one **Durable Object** instance (named by conversation ID). It
maintains active WebSocket connections for that conversation's participants.

```
HTTP request to Worker
  │
  │  GET /api/ws/:conversationId?token=JWT
  │
  Worker validates JWT
  Worker routes to Durable Object via:
    env.CHAT_ROOM.get(
      env.CHAT_ROOM.idFromName(conversationId)
    ).fetch(request)
  │
  Durable Object upgrades to WebSocket
  Stores session: userId → WebSocket
  │
  On new message (HTTP route handler):
    Worker calls Durable Object:
      /broadcast endpoint with event JSON
  Durable Object delivers to all connected sessions
```

---

## Data Flow: QR Device Pairing

See [pairing.md](pairing.md) for the full protocol.

```
Existing device (A)             Worker                       New device (B)
  │                                │                              │
  │ 1. Generate E_A + pairingSecret│                              │
  │ 2. POST /devices/pairing/create│                              │
  │───────────────────────────────►│ store pending session        │
  │◄───────────────────────────────│ expiresAt                    │
  │ 3. Render QR (secret only in   │                              │
  │    the QR payload)             │                              │
  │                                │   4. Scan / paste QR         │
  │                                │◄─────────────────────────────│
  │                                │   5. POST .../:id/join with  │
  │                                │      E_B + AEAD proof        │
  │ 6. GET .../:id (poll)          │                              │
  │───────────────────────────────►│                              │
  │◄───────────────────────────────│ status=joined + proof        │
  │ 7. Derive shared secret,       │                              │
  │    verify AEAD proof locally   │                              │
  │ 8. POST .../:id/approve        │                              │
  │───────────────────────────────►│ create/promote device        │
  │◄───────────────────────────────│ deviceId                     │
  │ 9. Unlock the Key Vault        │                              │
  │    on the new device           │                              │
  │───────────────────────────────►│ read user identity key       │
  │                                │   10. Fetch user envelopes   │
  │                                │◄─────────────────────────────│
  │                                │      11. decrypt envelopes   │
```

The pairing secret never reaches the Worker. Approval is restricted to the
device that created the session, and the proof binds the session id,
installation id, and joining identity key.

---

## Local Storage (Flutter)

### sqflite tables (schema version 18)

| Table | Purpose |
|---|---|
| `messages` | Cached message records (encrypted + decrypted, with `nonce`, `auth_tag`, `key_epoch`) |
| `chats` | Cached conversation metadata (profile_a_id, profile_b_id, key_epoch, key_rotation_required) |
| `chat_settings` | Per-chat restricted/muted/pinned/deleted flags |
| `user_profiles` | Cached profile data (username, banner, bio, avatar, is_private, profile_type) |
| `chat_user_state` | Per-chat unread_count, last_message_sender_profile_id |
| `media` | Cached media metadata (path, view policy, TTL) |
| `message_reactions` | Cached reaction emoji per message+profile |

### flutter_secure_storage

- JWT access token
- Installation id
- v2 X25519 identity key seed and public key (per account)
- v2 device id (per account)
- Conversation keys per `conversation + epoch`
- Pairing ephemeral seed and secret while a session is pending

---

## Authentication Flow

```
Client                        Worker (Turso)
  │                               │
  │  POST /api/auth/register      │
  │  {username, password}         │
│──────────────────────────────►│
  │                               │ Hash password (PBKDF2-SHA256, 100k iterations)
  │                               │ INSERT user + user_profiles
  │◄──────────────────────────────│
  │  {token, user}                │
  │                               │
  │  POST /api/devices/v2/register│
  │  {installationId, identityPublicKey}  │ ← Flutter generates keys locally first
  │──────────────────────────────►│ Store public keys only
  │◄──────────────────────────────│
  │  {ok}                         │
```

---

## Message Expiry Architecture

Disappearing timers start on read, never on send:

```
Worker receives POST /api/chats/:id/read
  │
  ├── Marks deliveries read and broadcasts the read receipt
  ├── Timer = "disappear immediately"
  │     DELETE messages rows, recompute last_message_at,
  │     broadcast message_deleted, refresh both inboxes
  │
  └── Timer > 0
        SET expires_at = now + timer on the newly read messages

Worker receives GET /api/chats/:id/messages
  └── WHERE expires_at IS NULL OR expires_at > unixepoch()
      (never return expired messages, even before cleanup)

Scheduled cleanup (each trigger, throttled to once a minute):
  └── For messages with expires_at <= unixepoch():
        DELETE messages rows, recompute last_message_at,
        broadcast message_deleted, refresh both inboxes

Flutter client:
  ├── Purges locally expired rows on conversation load and when a timer elapses
  ├── Removes messages on message_deleted WebSocket events
  └── Filters expired rows out of local reads
```

---

## Table Summary (Turso / libSQL)

```sql
users                  (id, username, password_hash, email, google_id,
                         email_verified, created_at)
token_revocations      (jti, user_id, expires_at)
user_profiles          (id, user_id, username, name, pronouns, bio_work,
                         bio_based_in, avatar_url, banner_url,
                         profile_type, is_private, created_at, updated_at)
followers              (follower_profile_id, following_profile_id, created_at,
                        is_followed_by, is_following)
pending_requests       (id, sender_id, receiver_id, type, content,
                        is_approved, is_declined, created_at)
chats                  (id, profile_a_id, profile_b_id, initiated_by_profile_id,
                       disappearing_timer, created_at, last_message_at,
                       last_message_sender_profile_id, key_epoch,
                       key_rotation_required)
messages               (id, chat_id, sender_profile_id, type, reply_to_id,
                        created_at, expires_at, effect_id, media_id,
                        sender_device_id, ciphertext, nonce, auth_tag,
                        key_epoch, delivered_at, read_at)
user_identity_keys     (user_id, vault_id, public_key, private_key_envelope,
                        created_at, updated_at)
chat_key_epochs        (chat_id, epoch, created_by_device_id, vault_id,
                        created_at)
chat_key_envelopes     (id, chat_id, epoch, recipient_user_id, sender_device_id,
                        ephemeral_public_key, nonce,
                        ciphertext, mac, created_at)
user_sessions          (id, user_id, installation_id, status,
                        identity_public_key, created_at, last_seen_at,
                        jti, revoked_at)
device_profile_mounts  (session_id, profile_id, mounted_at, PRIMARY KEY (session_id, profile_id))
pairing_tokens         (id, user_id, pairing_secret_encrypted, pairing_id,
                        manual_code, created_at, expires_at)
push_tokens            (user_id, push_recieve, push_show_content, created_at, updated_at)
sticker_cutouts        (id, creator_id, image_data, created_at)
user_limits            (user_id, scope, limit_value, period_start, period_end)
chat_key_epochs        (chat_id, epoch, created_by_device_id, vault_id, created_at)
chat_key_envelopes     (id, chat_id, epoch, recipient_user_id, sender_device_id,
                        ephemeral_public_key, nonce, ciphertext, mac, created_at)
group_key_envelopes    (id, group_id, epoch, recipient_user_id, sender_device_id,
                        ephemeral_public_key, nonce, ciphertext, mac, vault_id, created_at)
```

---

## Offline Synchronization

When a client reconnects after being offline:

1. Client calls `GET /api/chats` to refresh the conversation list.
2. For each conversation, `GET /api/chats/:id/messages?before=lastKnownMessageId` to paginate new messages.
3. Server returns only live (non-expired, non-unsent) messages; the client's local state is reconciled.
4. Local tombstones (`is_locally_deleted`) are preserved; deleted messages are excluded from display regardless of what the server returns.
5. Messages whose `expires_at` is in the past are filtered out both server-side and client-side.

---

## Cron Jobs (Worker scheduled, `0 * * * *`)

| Job | Throttle | Description |
|---|---|---|
| `cleanExpiredMessages` | 60s, 500/run | Deletes messages with `expires_at <= unixepoch()`, recomputes `last_message_at`, broadcasts `message_deleted` |
| `purgeExpiredMedia` | 200/run | Prunes R2 objects past `MEDIA_TTL_DAYS` (14), removes consumed/unviewed media rows, prunes usage rows |
| `pruneOperationalData` | N/A | Prunes token revocations, rate-limit buckets, email verification codes, expired pairing sessions; executes account data reset (deletes chats mentioning profiles, clears reset schedule at due time) and scheduled profile/account deletions at due time |

---

## Index Summary (Turso)

Current 24 indexes created by `worker/src/database/indexes.ts`; 16 redundant/old indexes dropped idempotently by `TURSO_DROP_INDEX_STATEMENTS`. Key indexes include:

- `idx_users_email`, `idx_users_google_id`
- `idx_user_profiles_user_id` on `user_profiles(user_id, profile_number)`
- `idx_user_sessions_user_status` on `user_sessions(user_id, status)`
- `idx_token_revocations_user` on `token_revocations(user_id)`
- `idx_chats_profile_a_last_msg` on `chats(profile_a_id, last_message_at DESC, created_at DESC)`
- `idx_chats_profile_b_last_msg` on `chats(profile_b_id, last_message_at DESC, created_at DESC)`
- `idx_messages_chat_active_latest` on `messages(chat_id, created_at DESC, id DESC)`
- `idx_messages_chat_sender_read` on `messages(chat_id, sender_profile_id, read_at)`
- `idx_message_reactions_message` on `message_reactions(message_id)`
- `idx_media_chat_id` on `media(chat_id)`
- `idx_media_views_media` on `media_views(media_id)`
- `idx_chat_user_state_profile` on `chat_user_state(profile_id, chat_id)`
- `idx_chat_key_envelopes_chat_epoch` on `chat_key_envelopes(chat_id, epoch, recipient_user_id)`
- `idx_followers_follower_profile` on `followers(follower_profile_id, created_at DESC)`
- `idx_followers_following_profile` on `followers(following_profile_id, created_at DESC)`
- `idx_pending_requests_receiver` on `pending_requests(receiver_id, type, is_declined, created_at DESC)`
- `idx_pending_requests_sender` on `pending_requests(sender_id, type)`
- `idx_push_tokens_user_id` on `push_tokens(user_id)`
- `idx_sticker_cutouts_creator_created` on `sticker_cutouts(creator_id, created_at DESC)`
- `idx_user_blocks_blocker` on `user_blocks(blocker_id, blocked_id)`
- `idx_user_blocks_blocked` on `user_blocks(blocked_id, blocker_id)`

Dropped indexes (idempotent): `idx_token_revocations_expires`, `idx_chats_profile_a`, `idx_chats_profile_b`, `idx_chats_last_message`, `idx_messages_chat_created`, `idx_messages_sender_created`, `idx_messages_reply_to`, `idx_messages_expires`, `idx_messages_media`, `idx_messages_sender_device`, `idx_message_reactions_profile`, `idx_media_sender_profile_id`, `idx_media_expires_consumed`, `idx_media_attached`, `idx_media_views_profile`, `idx_limits_scope_period`.

---

## API Route Base Paths

| Route | Base | Key Handlers |
|---|---|---|
| `/api/account` | accounts | details, recovery-email, verify-email, password, export, schedule-reset, cancel-deletion, cancel-reset, delete-sessions |
| `/api/auth` | auth | register, login, logout, me, check-username, google, oauth-callback, email, email/verify |
| `/api/users` | users | me, notifications, search |
| `/api/profiles` | profiles | username-available, media, users/me/profiles, :profileId (get/patch), avatar/banner/follow/mount/deactivate/reactivate/schedule-deletion/cancel-deletion/transfer, :profileId/follow/follower/mount, :profileId/followers/following/mates |
| `/api/requests` | requests | , message, :id/respond |
| `/api/chats` | chats | (post/create, patch/request, get, get/:id, patch/disappearing, post/block/:id), :id/messages (get/post, post/delete-for-me, post/read, patch/:messageId, post/reaction, get/post/key-epochs, get/post/key-envelopes) |
| `/api/devices` | devices | (get, v2/register, get/identity-keys/:userId, post/:id/disable/enable, delete/:id) |
| `/api/devices/pairing` | pairing | (post/init/claim/create/:id/join/:id/approve/:id/cancel, get/:id) |
| `/api/media` | media | (post/media, get/media/:id, post/media/:id/viewed, delete/media/:id) |
| `/api/stickers/cutouts` | stickers | (post, get, get/:id) |
| `/api/update/check` | update | post |
| `/api/push` | push | register/unregister |
| `/api/inbox` | inbox | batched chats/notes/requests/flicks seed |
| `/api/notes` | notes | create, list, get, delete, like, likes |
| `/api/p2p` | p2p | `transfers/:messageId/state` |
| `/api/calls` | calls | `ice-servers` (STUN + TURN), `notify` |

---

## Key Management & E2EE

- **Conversation keys** (XChaCha20-Poly1305): One per epoch, wrapped per user via `chat_key_envelopes` with AAD `["flexiyo-key-envelope-v2", chatId, epoch, recipientUserId]`.
- **Key epochs**: `chats.key_epoch` is the highest published epoch; `chat_key_epochs` records each published epoch. Publish is a compare-and-swap: `epoch = current + 1`, updated only when `key_epoch` still matches.
- **Session revocation**: `user_sessions` revocation prevents the affected session from accessing APIs; user envelopes are not rotated per device.
- **New devices**: Any device that unlocks the user's Key Vault unwraps the shared identity private key and can decrypt the user's envelopes.
- **Pairing**: Pre-login token flow (`POST /init` with encrypted key bundle, 3-min TTL, 8-char manual code, max 5 active tokens) and authenticated QR session flow (`create`/`join`/`approve`, 180s TTL, max 3 active sessions, proof `flexiyo-pairing-proof-v2`).

---

## Distributed Limits

| Scope | Default | Enforced by |
|---|---|---|
| `media_up` | 52MB/day (`MEDIA_DAILY_UPLOAD_BYTES`) | `reserveLimit` atomic |
| `media_down` | 200MB/day (`MEDIA_DAILY_DOWNLOAD_BYTES`) | `reserveLimit` atomic |
| `ai_neurons` | 100/day (`USER_WORKERS_AI_PER_DAY_LIMIT`) | Workers AI budget |
| `rate_limit` | Configurable per endpoint | In-memory + distributed helpers |
| Register | 10/min | `reserveLimit` |
| Login | 15/min | `reserveLimit` |
| Pairing claim | 10/min | `reserveLimit` |
| Check-username | 60/min | `reserveLimit` |

---

## Observability

- Worker: logs enabled (`head_sampling_rate = 0.1`), traces enabled (`head_sampling_rate = 0.1`, `persist = true`)
- Cloudflare Pages: logs/traces configured via wrangler.toml
- Durable Object: per-conversation metrics available via ChatRoom stats
