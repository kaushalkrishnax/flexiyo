# Play Store Compliance Check — Flexiyo v1.0.7 (Design A Key Vault)

## 1. Data Inventory (Key Vault, Auth, Export, Reset)

| Data Type | Storage | Encryption / Protection | Purpose |
| --- | --- | --- | --- |
| Messages & media | Turso/libSQL + private R2 (`flexiyo-media`) | Encrypted in transit (TLS) and at rest (XChaCha20-Poly1305, wrapped by per-user `MK`) | Core messaging & Flicks |
| Email & recovery email | Turso/libSQL (`users`) | TLS in transit | Account login, OTP verification, export delivery |
| Password hash | Turso/libSQL (`users.password_hash`) | PBKDF2-SHA256 salted hash | Login & password verification |
| Key Vault passphrase wrapper | Turso/libSQL (`user_key_vault.encrypted_mk`) | `AEAD(Argon2id(12-word passphrase, salt), MK)` | Offline decryption & Time Machine |
| Server-Assisted Recovery wrapper | Turso/libSQL (`recovery_blob`, `per_user_pepper_enc`) | `HKDF-SHA256(Argon2id(password, recovery_salt) \|\| per_user_pepper)`; pepper encrypted under `ServerKEK` (Workers Secrets only, never in DB) | Optional password + Email OTP recovery (ON by default; nulled atomically when Strict E2EE Mode is enabled) |
| Active session metadata | Turso/libSQL (`user_sessions`) | Device name, platform, timestamps (no raw tokens/IPs returned in `/vault/other-devices`) | Device management & Key Vault recovery guidance |
| Export archives | Private R2 (`flexiyo-exports`) | ZIP of encrypted ciphertext + `/key_blob.json` (passphrase wrapper ONLY; never `recovery_blob` or `per_user_pepper`) | User-requested data portability |

Never logged or stored in plaintext: login passwords, 12-word Key Vault Passphrases, `MK`, `VaultKey`, `RecoveryKey`, decrypted `per_user_pepper`, OTP codes, `vaultOtpToken`, or presigned GET URLs.

## 2. Play Console Data Safety Reminder

- **Do NOT claim the end-to-end encryption exemption for messages/media** while **Server-Assisted Recovery** is ON by default.
- Declare messages, photos, videos, audio, and email as **collected** and **encrypted in transit**.
- Clearly indicate that users can opt into **Strict E2EE Mode** in `Settings -> Key Vault Passphrase` to delete the server recovery wrapper.
- Provide a working **public web account deletion request URL** alongside in-app **Delete Account**.

## 3. Privacy Policy Update Bullets

- **Server-Assisted Recovery (default ON):** Chats are encrypted in transit and at rest. When enabled, your login password plus a one-time email verification code can decrypt your recovery wrapper to unlock chats on a new device.
- **Strict E2EE Mode (opt-in):** Turning Server-Assisted Recovery off permanently removes the server recovery wrapper (`recovery_blob` and encrypted `per_user_pepper`). Only your 12-word Key Vault Passphrase or an already logged-in device can unlock chats; Flexiyo cannot recover lost chats.
- **Server key protection & rotation:** Per-user recovery peppers are encrypted with a server-side master key (`ServerKEK`) stored only in Cloudflare Workers Secrets and supporting zero-downtime key rotation (`SERVER_KEK_CURRENT` / `SERVER_KEK_PREVIOUS`).
- **Data Export retention:** Requested exports contain only encrypted data and the offline passphrase wrapper (`/key_blob.json`). Download links are password-gated with a 24-hour gate window after email delivery and automatic R2 purge at `max(requested_at + 48h, email_sent_at + 24h)`.
- **Delete Account vs. Reset Account:** **Reset Account** (48h cancelable) hides/deletes only your own created messages and Flicks while keeping your account and relationships. **Delete Account** (30-day grace) schedules full account and associated data deletion.

## 4. Account Deletion & Child Safety Verification

- **In-app Delete Account:** Present in `lib/screens/settings/flexiyo_accounts_screen.dart` (`AccountsService.scheduleDeletion`, separate from 48-hour **Reset Account**).
- **Gap / Action Needed:** Ensure a **public web deletion request page/URL** is published and linked in Play Console Data Safety (allowing account + associated data deletion without requiring app installation).
- **In-app Reporting:** Accessible on Flicks (`lib/screens/flicks/flicks_overlay_screen.dart`), Profiles (`lib/screens/profile/profile_screen.dart`), and Chats (`lib/screens/chats/chat_info_screen.dart`).
- **Play Console Reminder:** Keep the published **Child Safety Standards (CSAE)** policy URL and point of contact active in Google Play Console.

## 5. Misleading Strings Found & Rewritten

| File | Previous Copy | Rewritten Copy |
| --- | --- | --- |
| `lib/screens/auth/login_screen.dart` | `"Flexiyo uses zero-knowledge encryption... end-to-end encrypted accounts cannot be recovered without your password or device keys."` | `"Chats are encrypted in transit and at rest. If you linked an email address, you can recover your account and use Server-Assisted Recovery if enabled. If you turned on Strict E2EE Mode, only your Key Vault Passphrase or another logged-in device can unlock your chats."` |
| `lib/screens/auth/login_screen.dart` | `"End-to-End Encrypted Messaging"` | `"Encrypted Messaging · Optional Strict E2EE"` |
| `lib/widgets/auth/email_verification_form.dart` | `"Flexiyo is end-to-end encrypted. An email is the only way to recover your account if you forget your password."` | `"An email lets you recover your account, verify Key Vault changes, and use Server-Assisted Recovery if enabled."` |
| `lib/features/key_vault/vault_screens.dart` | `"Recovery passphrase"` | `"Key Vault Passphrase"` (consistent everywhere) |
| `lib/features/time_machine/time_machine_screen.dart` | `"recovery passphrase"` | `"Key Vault Passphrase"` |
