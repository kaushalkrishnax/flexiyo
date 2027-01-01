# Encryption Design and Implementation

Flexiyo uses conversation-key encryption for all messages. It uses
per-conversation keys, XChaCha20-Poly1305 authenticated encryption, and
X25519-wrapped key distribution to each participant user.

The Worker never sees plaintext; Turso/libSQL stores one ciphertext per v2 message
rather than one copy per device.

---

## Version 2: Conversation Keys

### Primitives

| Purpose | Primitive |
|---|---|
| Message encryption | XChaCha20-Poly1305 (24-byte nonce, 16-byte tag) |
| Key wrapping | X25519 + HKDF-SHA256 + XChaCha20-Poly1305 |
| Key derivation | HKDF-SHA256, 32-byte output |
| Randomness | `Random.secure()` for conversation keys, secrets and nonces |
| Implementation | [`cryptography`](https://pub.dev/packages/cryptography) 2.x on the client |

### Key hierarchy

| Key | Lifetime | Stored where |
|---|---|---|
| Conversation key (32 bytes) | One key epoch | Client secure storage, once per epoch |
| Identity private seed (32 bytes) | Key Vault lifetime | Encrypted under the user's Key Vault Master Key |
| Identity public key | Key Vault lifetime | Turso `user_identity_keys` |
| Wrapping key | One envelope | Derived on demand, never stored |
| Pairing secret (32 bytes) | One pairing session | Initiator secure storage only |
| Pairing ephemeral private key | One pairing session | Initiator secure storage only |

The Worker stores public identity keys, opaque key envelopes, and epoch numbers.

### Message format

One v2 message row stores:

- `ciphertext` — XChaCha20-Poly1305 ciphertext (base64)
- `nonce` — 24-byte nonce (base64)
- `auth_tag` — 16-byte Poly1305 tag (base64)
- `key_epoch` — the conversation epoch used to encrypt it
- `encryption_version = 2`

Associated data is the JSON array:

```json
["flexiyo-message-v2", conversationId, messageId, keyEpoch]
```

`conversationId` is the public Base62 chat ID used by the client. Message
history, inbox preload, and pinned-message responses must preserve that ID
rather than exposing the database UUID, or associated-data authentication fails.

Any change to the conversation id, message id, or epoch makes decryption fail
with an authentication error. A failed decryption never returns partial
plaintext; the client keeps the message in its encrypted state.

Each encryption call generates a fresh 24-byte nonce with the library's CSPRNG.
A nonce is never reused with the same conversation key.

### Key envelopes

A conversation key is wrapped once per participant user:

1. Generate an ephemeral X25519 key pair.
2. Compute `shared = X25519(ephemeralPrivate, recipientIdentityPublic)`.
3. Derive `wrappingKey = HKDF-SHA256(shared, salt = nonce, info = aad)`.
4. Encrypt the 32-byte conversation key with XChaCha20-Poly1305.

New envelope associated data is the JSON array:

```json
["flexiyo-key-envelope-v2", chatId, epoch, recipientUserId]
```

The user's X25519 identity public key is shared across their devices. Its
private key is encrypted under the active Key Vault Master Key, so any device
that unlocks that vault can open the user's envelope. Chat envelopes are stored
in `chat_key_envelopes`; group envelopes are stored in `group_key_envelopes`.
Legacy envelopes retain their original device-bound associated data.

### Epoch lifecycle

- `chats.key_epoch` is the highest published epoch (0 = none).
- `chat_key_epochs` records each published epoch.
- Publishing an epoch is a compare-and-swap: `epoch = current + 1`, and the
  conversation row is updated only when its `key_epoch` still matches. Two
  concurrent creators therefore cannot fork an epoch; the loser re-reads and
  unwraps the winner's key.
- A publish contains one envelope for each participant user. Duplicate or
  foreign user ids are rejected.
- A send is rejected with `key_epoch_conflict` when its epoch is not current.
- Session revocation is enforced by `user_sessions`. It does not rotate
  conversation keys because envelopes are addressed to users rather than
  individual devices.

Conversation keys are cached in memory and in secure storage per
`userId + conversationId + epoch`. A missing unwrapped key triggers an envelope
fetch; there is no plaintext or stale-key fallback.

### Session bootstrap and pairing

- Each installation registers its own revocable `user_sessions` row.
- After a user unlocks the Key Vault, the client unwraps the shared identity
  private key and can decrypt all per-user chat and group envelopes.
- QR pairing remains available for session setup, but key envelopes are not
  copied or rotated per device. See [pairing.md](pairing.md).

### Device revocation

Revoking a session closes its sockets and prevents that session from accessing
authenticated APIs. Since envelopes are addressed to users, revocation does not
rotate conversation keys. A revoked device may still hold keys or plaintext it
already received.

---

## Known limitations

- **No per-message forward secrecy within an epoch.** Anyone who obtains a
  conversation key can decrypt every message encrypted under that epoch.
  Rotation limits the window but does not eliminate it.
- **Compromised installation.** An attacker who controls an authorized
  installation and its secure storage can read messages delivered to it. The
  protocol does not provide post-compromise security.
- **Revocation is forward-looking.** Revoking a device cannot erase keys or
  plaintext it already received.
- **Vault access is account-wide.** Any device with the user's passphrase can
  unlock the shared identity key and access that user's envelopes.
- **No independent audit.** The implementation has not been independently
  audited. Do not treat it as a replacement for a reviewed protocol in a
  high-risk deployment.
- **Metadata is visible.** The server sees participants, timestamps, message
  sizes, and epoch numbers. Message content, keys, and pairing secrets are not
  sent to the server.

---

## Related documents

- [pairing.md](pairing.md) — QR pairing protocol and trust assumptions
- [security.md](security.md) — threat model
- [architecture.md](architecture.md) — components and data flow