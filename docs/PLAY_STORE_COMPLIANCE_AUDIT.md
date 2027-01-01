# Flexiyo v1.0.7 — Exhaustive Google Play Store Policy Compliance Audit

**Audit date:** December 29, 2026  
**App version audited:** `1.0.7-beta.1+10014` (`pubspec.yaml:6`)  
**Package ID:** `com.flexiyo.flexiyo` (`android/app/build.gradle.kts:43`)  
**Merged manifest audited:** `build/app/intermediates/merged_manifests/productionRelease/processProductionReleaseManifest/AndroidManifest.xml`  
**AAB binary audited:** `build/app/outputs/bundle/productionRelease/app-production-release.aab`  
**Policy baseline:** Google Play Developer Program Policies (current as of December 2026)

---

## 1. Executive Risk Summary

| Status | Count | Meaning |
| --- | ---: | --- |
| `PASS` | 15 | Verified compliant against code, merged manifest, or AAB binary |
| `FIX_REQUIRED` | 10 | Must fix in code/config/backend before Google Play production submission (5 **Critical Blockers**) |
| `PLAY_CONSOLE_DECLARATION` | 7 | Requires accurate form answers, justification, or demo video in Play Console |
| `MANUAL_OWNER_ACTION` | 8 | Requires owner action outside repo (hosted web pages, reviewer accounts, closed testing, legal identity) |
| `N/A` | 3 | Not applicable to Flexiyo's current feature set |

### Blockers (Must Fix Before Play Upload)

1. **CRITICAL — Self-Hosted Dynamic Code/APK Download (`globallydynamic:selfhosted` + `workers/gdd`)**  
   `android/app/build.gradle.kts:54-58,130`, `android/ai_pack/build.gradle.kts:35`, `workers/gdd/dist/release/ai_pack-arm64-v8a.zip`  
   The app embeds `com.jeppeman.globallydynamic.android:selfhosted:1.3.0` and downloads signed split APK zips containing native executable `.so` binaries (`libonnxruntime.so`, `libonnxruntime4j_jni.so`) from `https://flexiyo-gdd.kaushalkrishnax.workers.dev`, triggering Android's `PackageInstaller` / "unknown apps" prompt (`lib/services/cutout/ai_pack_service.dart:79`). Google Play strictly forbids downloading executable code or APKs outside Play (`Device and Network Abuse`, `answer/16559646`). **Fix:** Use a `play` product flavor powered by **Google Play Feature Delivery** (`com.google.android.play:feature-delivery`) — `:ai_pack` is already structured as an AAB dynamic feature module (`ai_pack/lib/.../libonnxruntime.so`).
2. **CRITICAL — In-App APK Self-Updater & `REQUEST_INSTALL_PACKAGES`**  
   `android/app/src/main/AndroidManifest.xml:17`, `android/app/src/main/kotlin/com/flexiyo/flexiyo/MainActivity.kt:103-111,592-611,717-727`, `lib/services/update_service.dart:95-179`, `lib/screens/settings/settings_screen.dart:439-449`  
   The app declares `REQUEST_INSTALL_PACKAGES` and downloads/installs `app-update.apk` directly. Prohibited in Play builds (`answer/16559646`, `answer/12085295`). **Fix:** Remove `REQUEST_INSTALL_PACKAGES`, `installApk`, `openInstallSettings`, and the APK download updater from the Play flavor (use Google Play In-App Updates or hide behind a `sideload` flavor flag).
3. **CRITICAL — Stubbed In-App Report, Block & Restrict Actions (UGC & CSAE)**  
   - Report is a fake `SnackBar` with NO backend call in **all three screens**:
     - `lib/screens/flicks/flicks_overlay_screen.dart:605-608`
     - `lib/screens/profile/profile_screen.dart:510-513`
     - `lib/screens/chats/chat_info_screen.dart:124-127`
   - Profile Restrict & Block are fake `SnackBar`s with NO backend call:
     - `lib/screens/profile/profile_screen.dart:502-509`
   - Violates **User-Generated Content (`answer/9876937`)** and **Child Safety Standards (`answer/14747720`)** which require working, real in-app reporting and user blocking. **Fix:** Wire all Report/Block/Restrict actions to real backend endpoints (with moderation queue + CSAE reporting category).
4. **CRITICAL — Missing Broad Gallery Permission Justification (`READ_MEDIA_IMAGES`)**  
   `android/app/src/main/AndroidManifest.xml:23-28`  
   Messaging/social apps generally do **not** qualify for broad `READ_MEDIA_IMAGES` / `READ_MEDIA_VISUAL_USER_SELECTED` access (`answer/16935362`, `answer/15800983`). The merged manifest already registers the Android Photo Picker backport (`com.google.android.gms.metadata.ModuleDependencies` lines `394-405`). **Fix:** Migrate gallery selection (including multi-select 1–10 images) to Android Photo Picker (`image_picker` / `pickMultiImage`) and remove `READ_MEDIA_IMAGES` and `READ_MEDIA_VISUAL_USER_SELECTED` from the manifest (or submit Play Console justification if custom in-app gallery browser is strictly kept).
5. **CRITICAL — Ads Declaration Conflict (`KlipyAd` OpenRTB Ads Present)**  
   `lib/services/klipy_service.dart:85-135,137-189,289-310`  
   `KlipyAd` renders HTML ad units (`PubAPIAd`, `/advertisements/callback/used/...`) and sends device make/model/OS/connection type (OpenRTB codes) to `https://api.klipy.com/api/v1`. Play Console **CANNOT** declare `Contains ads: No` while `KlipyAd` is active. **Decision needed:** Either declare `Contains ads: Yes` (+ disclose device info/search queries for Advertising in Data Safety) OR strip/disable `KlipyAd` rendering and ad metadata parameters in Play builds.

### High-Priority Fixes (Before Production Review)

6. **Missing In-App Privacy Policy, Terms of Service & CSAE Links** — Not present in `lib/screens/settings/settings_screen.dart` or auth screens, and no hosted web pages exist in `web/` (`answer/10144311`, `answer/9876937`, `answer/14747720`).
7. **Missing Public Web Account Deletion URL** — In-app `Delete Account` exists (`lib/screens/settings/flexiyo_accounts_screen.dart:219,616`), but no public web deletion page exists in `web/` (`answer/13327111`).
8. **Terms of Use / Community Guidelines Acceptance Before UGC Creation** — No explicit pre-UGC acceptance screen/checkbox was found in auth/signup flow (`answer/9876937`).
9. **Disguised Launcher Icons & Theme Labels (Policy Risk — Owner Approval Required)** — `app_theme_preset.dart:266-445` and `AndroidManifest.xml:132-191` swap launcher icon & app name to `"Bloom"`, `"Calc"`, `"Weather"`, `"Journal"`, `"Terminal"` with descriptions like `"Clean gallery style disguise."` and `"Warm spiral notebook disguise."`. Original geometric vectors do NOT clone OEM brand logos, but concealing app identity/purpose carries review risk under **Deceptive Behavior / Impersonation** (`answer/9888374`, `answer/17006354`). Recommend describing them transparently as customizable app icon themes in-app and in store listing, removing `"disguise"` copy.
10. **Remaining README.md Blanket E2EE Claims** — `README.md:7,148,221` still states `"server stores ciphertext it has no way to read"` and `"zero-knowledge message transport"`. Align store listing/README with Design A (`Server-Assisted Recovery ON` default vs `Strict E2EE Mode` opt-in).

---

## 2. Complete Feature-by-Feature Compliance Matrix

| # | Feature / File | Google Play Policy + Article URL | Status | Evidence | Exact Fix / Play Console Action |
| --- | --- | --- | --- | --- | --- |
| A1 | Target API Level (`targetSdk`) | Target API Level (`answer/11926878`) | `PASS` | Merged manifest line 9: `android:targetSdkVersion="36"`, `minSdkVersion="24"`; `android/app/build.gradle.kts:20`: `compileSdk = 37` | Meets Android 16 (API 36) mandatory requirement (since Aug 31, 2026). |
| A2 | 64-bit & 16 KB Memory Page Size | 64-bit & 16 KB Page Size (`answer/17492799`) | `PASS` | Verified ALL 20 64-bit `.so` files (`arm64-v8a` & `x86_64`) across `base` and `ai_pack` in `app-production-release.aab` have `min_align >= 0x4000` (16 KB) or `0x10000` (64 KB). See Section 3 table. | No native rebuild needed; monitor future plugin upgrades. |
| A3 | R8 / ProGuard Shrinking & Optimization | Technical Quality (`answer/17492799`, `answer/18852573`) | `PASS` | `android/app/build.gradle.kts:91-96`: `isMinifyEnabled = true`, `isShrinkResources = true`, `proguard-android-optimize.txt` + `proguard-rules.pro`. | Ready for Feb 15, 2027 DEX/memory optimization deadline. |
| A4 | Zero-Tap Sign-In Restore Credentials | Technical Quality Roadmap (`answer/18852573`) | `MANUAL_OWNER_ACTION` | Not yet integrated (`androidx.credentials` is present via `google_sign_in`, not Restore Credentials). | Track on post-v1.0.7 roadmap (April 2027 deadline). |
| B1 | `READ_MEDIA_IMAGES`, `READ_MEDIA_VISUAL_USER_SELECTED`, `READ_EXTERNAL_STORAGE` | Photo & Video Permissions (`answer/16935362`, `answer/15800983`) | `FIX_REQUIRED` | `AndroidManifest.xml:23-28`; merged manifest lines `32-40`. Photo Picker backport already merged (`lines 394-405`). | Migrate gallery picks to Android Photo Picker and remove broad media permissions for Play flavor (or submit Play Console justification). |
| B2 | `MANAGE_EXTERNAL_STORAGE` | All Files Access (`answer/10467955`) | `PASS` | Absent from both source and merged manifest. P2P saves use `MediaStore.Downloads` (`MainActivity.kt:629-658`). | Continue using SAF / MediaStore for Time Machine `.zip` imports and attachments. |
| B3 | `REQUEST_INSTALL_PACKAGES` | Request Install Packages (`answer/12085295`) | `FIX_REQUIRED` | `AndroidManifest.xml:17`, merged manifest line 26, `MainActivity.kt:103-111,592-611,717-727`, `lib/services/update_service.dart:95-179`. | **BLOCKER:** Remove from Play flavor (strip via manifest/flavor separation). |
| B4 | `WRITE_EXTERNAL_STORAGE` (maxSdkVersion 28) | Scoped Storage (`answer/16558241`) | `PASS` | Merged manifest lines `86-88`, injected by `camera_android_camerax` with `android:maxSdkVersion="28"`. | Properly scoped to legacy Android 9 and below. |
| B5 | `BLUETOOTH` (maxSdkVersion 30) & `BLUETOOTH_CONNECT` | Sensitive Permissions (`answer/16558241`) | `PASS` | `AndroidManifest.xml:13`, merged manifest lines `22,98-100` (`audioswitch`). `MainActivity.kt:425-467` checks permission before fallback adapter read. | Used strictly for call audio routing; gracefully falls back when denied. |
| B6 | `CAMERA`, `RECORD_AUDIO`, `POST_NOTIFICATIONS` | Sensitive Permissions (`answer/16558241`) | `PASS` | `AndroidManifest.xml:19-22`; merged manifest lines `28-31`. Hardware features marked `android:required="false"` (lines `42-50`). | Used for calls, camera capture, voice notes, QR scanning, and notifications. |
| B7 | Contacts / Call Log / SMS / Location / `QUERY_ALL_PACKAGES` / Exact Alarm / `SYSTEM_ALERT_WINDOW` / `AD_ID` | Restricted Permissions (`answer/16558241`) | `PASS` | None present anywhere in merged `productionRelease/AndroidManifest.xml`. Verified `com.google.android.gms.permission.AD_ID` is absent. | Clean; note `ACCESS_LOCAL_NETWORK` (API 37+) declaration will apply Aug 25, 2027 if needed. |
| B8 | `USE_FINGERPRINT` (deprecated) | Permissions hygiene | `PASS` | Merged manifest line 90, injected by `androidx.biometric:1.1.0` alongside `USE_BIOMETRIC` (line 14). | Safe; standard AndroidX biometric compatibility. |
| C1 | Dynamic AI Pack (`globallydynamic:selfhosted` + `workers/gdd`) | Device & Network Abuse (`answer/16559646`) | `FIX_REQUIRED` | `android/app/build.gradle.kts:54-58,130`, `android/ai_pack/build.gradle.kts:35`, `workers/gdd/src/index.ts`, `workers/gdd/dist/release/ai_pack-arm64-v8a.zip` (serves `ai_pack-arm64_v8a_3.apk` with `libonnxruntime.so`). | **CRITICAL BLOCKER:** Replace `globallydynamic:selfhosted` with Google Play Feature Delivery (`com.google.android.play:feature-delivery`) in Play flavor so native `.so` binaries are delivered exclusively by Google Play. |
| C2 | AI Pack Stream Error Handling | Minimum Functionality (`answer/13965279`) | `PASS` *(fixed)* | `lib/services/cutout/ai_pack_service.dart:52-61` previously swallowed errors via `onError: (_) {}`. | **Fixed in this pass:** now transitions to `AiPackError` with user-friendly message instead of stalling. |
| C3 | Foreground Services (`CallService` & `P2pTransferService`) | Foreground Service Requirements (`answer/13392821`, `answer/16965181`) | `PLAY_CONSOLE_DECLARATION` | `AndroidManifest.xml:205-212`; `CallService.kt:221-296` (`phoneCall\|microphone\|camera\|mediaProjection`); `P2pTransferService.kt:48-56` (`dataSync`). No `BOOT_COMPLETED` launch exists. | Submit Play Console FGS declarations & demo videos using exact scripts in Section 4C. |
| C4 | `USE_FULL_SCREEN_INTENT` | Full-Screen Intent (`answer/16558241`, `answer/16965181`) | `PASS` *(fixed)* + `PLAY_CONSOLE_DECLARATION` | `AndroidManifest.xml:15`; `CallService.kt:463-469` — previously called `setFullScreenIntent` unconditionally without checking `canUseFullScreenIntent()`. | **Fixed in this pass:** checks `notificationManager.canUseFullScreenIntent()` on API 34+, falls back to heads-up notification. Declare in Play Console (Section 4D). |
| C5 | Cleartext HTTP Traffic (`usesCleartextTraffic`) | Network Security / User Data (`answer/10144311`) | `PASS` *(fixed)* | Merged manifest line 109 previously had `android:usesCleartextTraffic="true"` injected by `globallydynamic:selfhosted:1.3.0`. | **Fixed in this pass:** added `android:usesCleartextTraffic="false"` with `tools:replace="android:usesCleartextTraffic"` in `AndroidManifest.xml`. |
| C6 | `FLAG_SECURE` on Sensitive Screens | System Integrity (`answer/16559646`) | `PASS` | `lib/core/screen_security.dart`, `MainActivity.kt:120-128`; enabled on `media_viewer_screen.dart:106` and `flicks_overlay_screen.dart:494`. | Never bypasses other apps' `FLAG_SECURE`. Consider also enabling on Key Vault Passphrase display screen as defense-in-depth. |
| C7 | Screen Sharing Consent (`mediaProjection`) | Device & Network Abuse (`answer/16559646`) | `PASS` | `CallService.kt:227-262` only promotes `mediaProjection` when `screenSharing == true`, triggered by user action with ongoing call notification showing `"Sharing screen"`. | Compliant. |
| D1 | Privacy Policy URL (in-app + Play Console) | User Data & Privacy Policy (`answer/10144311`) | `MANUAL_OWNER_ACTION` | No hosted Privacy Policy page in `web/` and no link in `lib/screens/settings/settings_screen.dart` or auth screens. | Publish hosted HTTPS URL covering all items in Section 5, add in-app link in Settings + Auth, and enter in Play Console. |
| D2 | Data Safety Accuracy & Design A Encryption | Data Safety (`answer/10787469`, `answer/11416267`) | `PLAY_CONSOLE_DECLARATION` | `PLAY_STORE_COMPLIANCE_CHECK.md:17-22`; `settings_screen.dart:83`, `pubspec.yaml:2`, `web/index.html`, `web/manifest.json` updated in this pass. | Do **NOT** claim E2EE exemption while Server-Assisted Recovery is ON by default. Copy exact answers from Section 4A. |
| D3 | Account Deletion (in-app + public web URL) | Account Deletion (`answer/13327111`, `answer/10144311`) | `MANUAL_OWNER_ACTION` | In-app `Delete Account` exists (`lib/screens/settings/flexiyo_accounts_screen.dart:219,616`). No public web deletion URL exists in `web/`. | Publish public web deletion request URL (no app reinstall required) and link in Play Console Data Safety. |
| E1 | UGC: Pre-UGC Terms Acceptance | User-Generated Content (`answer/9876937`) | `FIX_REQUIRED` | No Terms of Use / Community Guidelines acceptance gate found in signup/onboarding flow. | Add explicit Terms & Community Guidelines acceptance before account creation / first UGC upload. |
| E2 | UGC: In-App Reporting & Blocking | UGC (`answer/9876937`) & Child Safety (`answer/14747720`) | `FIX_REQUIRED` | Stubbed `SnackBar`s only: `flicks_overlay_screen.dart:605-608`, `profile_screen.dart:502-513`, `chat_info_screen.dart:124-127`. | **BLOCKER:** Wire Report (with reason selector including CSAM/CSAE) and Profile Block/Restrict to real backend APIs + moderation workflow. |
| E3 | Child Safety Standards (CSAE/CSAM) | Child Safety Standards (`answer/14747720`) | `MANUAL_OWNER_ACTION` | Mandatory for Social apps. No published CSAE standards URL in repo yet. | Publish HTTPS CSAE policy page (Section 5), add real in-app feedback/report flow (E2), and enter contact email in Play Console. |
| E4 | Anonymous/Stranger Chat & Target Age | Age-Restricted (`answer/16302250`), Target Audience (`answer/9867159`) | `PASS` | Grep across `lib/`, `web/`, `worker/src/`, `README.md` returned **zero** claims of anonymous chat, random stranger chat, or dating. | Set target audience in Play Console to **13+ (or 18+)** — never under 13 without full Families Policy compliance. |
| E5 | Content Ratings (IARC) | Content Ratings (`answer/9898843`, `answer/9859655`) | `PLAY_CONSOLE_DECLARATION` | Social/messaging app with UGC, 1-to-1 text/voice/video chat, photo/video sharing. | Complete IARC questionnaire in Play Console (Section 4B). |
| F1 | 10 Theme Pairs & Alternate Launcher Icons | Impersonation (`answer/9888374`), Deceptive Behavior (`answer/17006354`) | `FIX_REQUIRED` | `app_theme_preset.dart:266-445`, `AndroidManifest.xml:132-191`. Aliases rename app to `"Bloom"`, `"Calc"`, `"Weather"`, `"Journal"`, `"Terminal"`; artwork (`ic_launcher_calc_fg.xml`) is original geometric vector (no OEM logo copy). | **Owner decision required (not deleted):** Remove `"disguise"` phrasing in theme descriptions, disclose customizable launcher icons openly in store listing, confirm no icon mimics Google/Samsung/Apple system apps. |
| F2 | Misleading Blanket E2EE Claims | Deceptive Behavior (`answer/17006354`) | `FIX_REQUIRED` *(partially fixed)* | Fixed in `settings_screen.dart:83`, `pubspec.yaml:2`, `web/index.html:22,31,36,53`, `web/manifest.json:8`. Remaining: `README.md:7,148,221`. | Update `README.md` and ensure Play Store listing never claims `"not even Flexiyo can read"` for default Server-Assisted Recovery mode. |
| F3 | No Review Evasion | Deceptive Behavior (`answer/17006354`) | `PASS` | No logic detects Google Play reviewers, emulators, or test accounts to hide features. | Compliant with Oct 29, 2026 review-evasion clarification. |
| F4 | Store Metadata Policy | Metadata (`answer/9898842`) | `MANUAL_OWNER_ACTION` | Draft listing not stored in repo. | Keep title <= 30 chars, short desc <= 80 chars, no emojis/ALL CAPS/keyword stuffing/awards/prices. |
| F5 | Minimum Functionality & App Quality | Minimum Functionality (`answer/13965279`) | `FIX_REQUIRED` | Stubbed Report/Block/Restrict SnackBars (see E2) and silent AI pack stream errors (fixed in C2). | Replace all stubbed actions before submission. |
| G1 | iTunes Music Cards & Preview Audio | Intellectual Property (`answer/9888072`) | `PASS` | `lib/services/music/itunes_music_service.dart:112-120` fetches public iTunes Search metadata & 30s preview URLs only (no full-track download/rebroadcast). | Do not use Apple Music logos or copyrighted album art in Play Store screenshots. |
| G2 | KLIPY GIFs & Stickers + Watermark | Intellectual Property (`answer/9888072`) | `PASS` | `assets/images/klipy_watermark.png` bundled for attribution; uses official `https://api.klipy.com/api/v1`. | Ensure KLIPY watermark stays visible where required by KLIPY TOS; avoid copyrighted characters in store screenshots. |
| G3 | Custom Emoji, Theme SVGs, Rive, Audio | Intellectual Property (`answer/9888072`) | `MANUAL_OWNER_ACTION` | `assets/audio/call_incoming.mp3`, `call_ringing.mp3`, `assets/rive_anims/flexiyo_flicks.riv`, `assets/themes/icons/`. | Confirm commercial redistribution license / original authorship for bundled MP3 ringtones and `.riv` animation. |
| G4 | `edge_sam_3x` AI Model License & Scope | IP (`answer/9888072`), AI-Generated Content (`answer/14094294`) | `PASS` | On-device segmentation utility only (cuts out user-selected photos into stickers; no generative AI, deepfakes, or chatbots). | Retain EdgeSAM model license/attribution notice in open-source licenses screen. |
| H1 | Ads Declaration (`KlipyAd` OpenRTB) | Ads Policy / Data Safety (`answer/10787469`) | `FIX_REQUIRED` / `PLAY_CONSOLE_DECLARATION` | `lib/services/klipy_service.dart:85-135,137-189,289-310` integrates HTML ads (`PubAPIAd`) & sends device hardware/network metadata. | **BLOCKER:** Declare `Contains ads: Yes` in Play Console OR remove/disable `KlipyAd` + OpenRTB parameters in Play builds. |
| H2 | Payments Policy / Paid Digital Goods | Payments (`answer/9858738`) | `N/A` | Zero subscriptions, IAPs, or external payment links found in app. | Re-audit if paid features are introduced later. |
| I1 | App Access (Reviewer Test Credentials) | App Access (`answer/9859455`) | `MANUAL_OWNER_ACTION` | App requires login + Key Vault unlock to inspect chat/call/Flicks screens. | Provide 2 unlocked reviewer accounts (2FA off, Key Vault unlocked/documented) so reviewers can also test Account Deletion safely. |
| I2 | Trader Status Declaration | Trader Status (`answer/18100766`) | `MANUAL_OWNER_ACTION` | Mandatory since November 2026. | Complete in Play Console Account Details. |
| I3 | Personal Account Closed Testing | Testing Requirements (`answer/14151465`) | `N/A` *(or `MANUAL_OWNER_ACTION`)* | Applies if publishing under a personal developer account created after Nov 2023. | Run **12 continuously opted-in testers for 14 consecutive days** before applying for Production access. |
| I4 | Public vs Legal Identity & Account Transfer | Account Transfer (April 2026) | `N/A` | Informational operational rule. | Use official Play Console Transfer ownership flow if ever moving the app. |

---

## 3. Merged Android Manifest & Native `.so` Audit Table

### 3A. Every `<uses-permission>` in Merged `productionRelease/AndroidManifest.xml`

| Permission | Source | Scope / MaxSdk | Audit Status |
| --- | --- | --- | --- |
| `INTERNET` | App manifest | All | `PASS` |
| `ACCESS_NETWORK_STATE` | App manifest | All | `PASS` |
| `WAKE_LOCK` | App manifest | All | `PASS` |
| `USE_BIOMETRIC` | App manifest | All | `PASS` |
| `USE_FINGERPRINT` | `androidx.biometric:1.1.0` | All (deprecated) | `PASS` |
| `FOREGROUND_SERVICE` | App manifest | All | `PASS` |
| `FOREGROUND_SERVICE_DATA_SYNC` | App manifest | All | `PLAY_CONSOLE_DECLARATION` (`P2pTransferService`) |
| `FOREGROUND_SERVICE_PHONE_CALL` | App manifest | All | `PLAY_CONSOLE_DECLARATION` (`CallService`) |
| `FOREGROUND_SERVICE_MICROPHONE` | App manifest | All | `PLAY_CONSOLE_DECLARATION` (`CallService`) |
| `FOREGROUND_SERVICE_CAMERA` | App manifest | All | `PLAY_CONSOLE_DECLARATION` (`CallService`) |
| `FOREGROUND_SERVICE_MEDIA_PROJECTION` | App manifest | All | `PLAY_CONSOLE_DECLARATION` (`CallService`) |
| `MODIFY_AUDIO_SETTINGS` | App manifest | All | `PASS` |
| `BLUETOOTH_CONNECT` | App manifest | API 31+ | `PASS` (runtime checked) |
| `BLUETOOTH` | `audioswitch` | `maxSdkVersion="30"` | `PASS` |
| `MANAGE_OWN_CALLS` | App manifest | All | `PASS` |
| `USE_FULL_SCREEN_INTENT` | App manifest | All | `PASS` *(fixed API 34+ check)* + `PLAY_CONSOLE_DECLARATION` |
| `REQUEST_INSTALL_PACKAGES` | App manifest | All | **`FIX_REQUIRED` (BLOCKER)** — remove from Play flavor |
| `CAMERA` | App manifest | All (`required="false"`) | `PASS` |
| `RECORD_AUDIO` | App manifest | All (`required="false"`) | `PASS` |
| `POST_NOTIFICATIONS` | App manifest | API 33+ | `PASS` |
| `READ_MEDIA_IMAGES` | App manifest | API 33+ | **`FIX_REQUIRED` (BLOCKER)** — migrate to Photo Picker |
| `READ_MEDIA_VISUAL_USER_SELECTED` | App manifest | API 34+ | **`FIX_REQUIRED` (BLOCKER)** — remove with `READ_MEDIA_IMAGES` |
| `READ_EXTERNAL_STORAGE` | App manifest | `maxSdkVersion="32"` | `PASS` (legacy; removable once Photo Picker used) |
| `WRITE_EXTERNAL_STORAGE` | `camera_android_camerax` | `maxSdkVersion="28"` | `PASS` |
| `VIBRATE` | `flutter_local_notifications` / plugin | All | `PASS` |
| `com.google.android.c2dm.permission.RECEIVE` | Firebase Messaging | All | `PASS` |
| `com.flexiyo.flexiyo.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION` | AndroidX | `signature` | `PASS` |
| `com.google.android.gms.permission.AD_ID` | — | — | **ABSENT** (`PASS`) |

### 3B. Foreground Services & Alternate Launcher `<activity-alias>` Entries

| Component | Type / Label | Exported | Notes |
| --- | --- | --- | --- |
| `.P2pTransferService` | `dataSync` | `false` | User-initiated WebRTC P2P file transfer with ongoing progress notification & Cancel action |
| `.CallService` | `phoneCall\|microphone\|camera\|mediaProjection` | `false` | Incoming/ongoing/missed voice & video calls + opt-in screen sharing; never launched from `BOOT_COMPLETED` |
| `com.jeppeman.globallydynamic.globalsplitinstall.InstallService` | (no FGS type) | `false` | **`FIX_REQUIRED` (BLOCKER):** remove with `globallydynamic:selfhosted` |
| `.MainActivityDefault` | `Flexiyo` (`enabled="true"`) | `true` | Default launcher icon |
| `.MainActivityMono`, `Pulse`, `Phantom`, `Pixel` | `Mono`, `Pulse`, `Phantom`, `Pixel` | `true` (`enabled="false"`) | Stylized theme variants |
| `.MainActivityBloom`, `Calc`, `Weather`, `Journal`, `Terminal` | `Bloom`, `Calc`, `Weather`, `Journal`, `Terminal` | `true` (`enabled="false"`) | Disguised theme variants (original geometric vectors; document openly, drop `"disguise"` wording) |

### 3C. Native `.so` Libraries — 64-bit & 16 KB ELF LOAD Alignment (`app-production-release.aab`)

| Module | ABI | Library | Bits | Min `p_align` | Status |
| --- | --- | --- | ---: | --- | --- |
| `ai_pack` | `arm64-v8a` | `libonnxruntime.so` | 64 | `0x4000` (16 KB) | `PASS` |
| `ai_pack` | `arm64-v8a` | `libonnxruntime4j_jni.so` | 64 | `0x4000` (16 KB) | `PASS` |
| `ai_pack` | `x86_64` | `libonnxruntime.so` | 64 | `0x4000` (16 KB) | `PASS` |
| `ai_pack` | `x86_64` | `libonnxruntime4j_jni.so` | 64 | `0x4000` (16 KB) | `PASS` |
| `base` | `arm64-v8a` | `libapp.so`, `libflutter.so` | 64 | `0x10000` (64 KB) | `PASS` |
| `base` | `arm64-v8a` | `libbarhopper_v3.so`, `libdartjni.so`, `libdatastore_shared_counter.so`, `libimage_processing_util_jni.so`, `libjingle_peerconnection_so.so`, `librive_native.so`, `libsqlite3.so`, `libsurface_util_jni.so` | 64 | `0x4000` (16 KB) | `PASS` |
| `base` | `x86_64` | `libapp.so`, `libflutter.so` | 64 | `0x10000` (64 KB) | `PASS` |
| `base` | `x86_64` | `libbarhopper_v3.so`, `libdartjni.so`, `libdatastore_shared_counter.so`, `libimage_processing_util_jni.so`, `libjingle_peerconnection_so.so`, `librive_native.so`, `libsqlite3.so`, `libsurface_util_jni.so` | 64 | `0x4000` (16 KB) | `PASS` |
| `base` / `ai_pack` | `armeabi-v7a` | 12 32-bit `.so` files | 32 | `0x1000`–`0x10000` | `N/A` (32-bit only; Android 16 KB requirement applies to 64-bit ABIs) |

---

## 4. Copy-Paste Play Console Declarations Sheet

### 4A. Data Safety Section

- **Does your app collect or share any required user data types?** `Yes`
- **Is all user data encrypted in transit?** `Yes` (HTTPS/WSS TLS enforced; `usesCleartextTraffic="false"`)
- **Do you provide a way for users to request that their data is deleted?** `Yes` (in-app Delete Account + public web deletion URL once published)
- **Do NOT claim the end-to-end encryption exemption** while Server-Assisted Recovery is ON by default.

| Data Type | Collected | Shared | Ephemeral | Required | Purpose |
| --- | --- | --- | --- | --- | --- |
| Name / Display Name | Yes | No | No | Yes | App functionality, Account management |
| Email address | Yes | No | No | Optional (needed for recovery/exports) | Account management, Security (OTP) |
| User IDs (account/profile/hashed KLIPY customerId) | Yes | Yes (hashed ID to KLIPY if GIFs used) | No | Yes | App functionality, Fraud prevention |
| Emails / Other in-app messages | Yes (encrypted at rest; Server-Assisted Recovery ON by default) | No | No | Yes | App functionality |
| Photos / Videos (chat media, avatars, Flicks) | Yes (encrypted at rest) | No | No | No | App functionality |
| Voice or sound recordings (voice notes) | Yes (encrypted at rest) | No | No | No | App functionality |
| Files and docs (attachments, P2P, export archives) | Yes (export ZIP encrypted in R2 up to 48h) | No | No | No | App functionality |
| In-app search history (GIF/music queries) | Yes (sent to KLIPY / iTunes Search API) | Yes (KLIPY / Apple iTunes) | Yes | No | App functionality |
| Device or other IDs (FCM push token, device model/OS/network type) | Yes | Yes (KLIPY if `KlipyAd` active) | No | Yes | App functionality, Advertising *(if `KlipyAd` kept)* |

### 4B. App Content Declarations

- **Ads:** `Yes` if `KlipyAd` remains active; `No` **only** after removing/disabling `KlipyAd` and OpenRTB parameters.
- **Target Audience:** `13+` (recommended) or `18+` (never under 13).
- **News / Government / Financial / Health apps:** `No` for all four.
- **Content Rating (IARC):** Social / Communication app; enables user-to-user text/voice/video chat and photo/video sharing; no gambling, no IAP.
- **App Access:** Provide 2 unlocked demo accounts (Account A & Account B, 2FA disabled, Key Vault unlocked) with clear step-by-step login instructions so reviewers can test messaging, calls, Flicks, and account deletion without hitting locked vaults.

### 4C. Foreground Service (FGS) Declarations + Demo Video Scripts

1. **`phoneCall` + `microphone` + `camera` (`CallService`)**
   - **Pre-set use case:** Voice/video calling & live communication.
   - **Functionality description:** Maintains an active user-initiated WebRTC 1-to-1 voice or video call, ringtone playback, microphone/camera capture, and ongoing call controls (Mute, Hang Up) when the user switches apps or locks the screen.
   - **User impact if deferred/interrupted:** Active calls would drop immediately and incoming call notifications/ringtones would fail to wake the user.
   - **Demo video script (30–45s):** Open Flexiyo -> place voice/video call from Device B -> Device A shows incoming call notification -> answer -> press Home so ongoing call notification with chronometer/Mute/Hang Up stays visible -> switch to another app -> return and hang up (notification dismisses cleanly).
2. **`mediaProjection` (`CallService`)**
   - **Pre-set use case:** Screen sharing during a live call.
   - **Functionality description:** Shares the user's screen during an active WebRTC call only after the user taps Share Screen and explicitly accepts Android's system MediaProjection consent dialog.
   - **User impact if deferred/interrupted:** Screen sharing stops immediately when the user switches to the app they are trying to share.
   - **Demo video script (20–30s):** Start active call -> tap Share Screen -> accept system MediaProjection dialog -> notification updates to `"Sharing screen"` -> press Home and open another app -> return and tap Stop Sharing.
3. **`dataSync` (`P2pTransferService`)**
   - **Pre-set use case:** User-initiated device-to-device file transfer.
   - **Functionality description:** Keeps an active, user-initiated direct WebRTC P2P file transfer running with a live progress notification and Cancel action when the screen turns off or the app is backgrounded.
   - **User impact if deferred/interrupted:** Large direct P2P file transfers would abort mid-stream when the user locks the screen.
   - **Demo video script (20–30s):** Start a P2P file transfer between two devices -> show ongoing progress notification with percentage and Cancel button -> lock/background app briefly -> return and show transfer completing cleanly.

### 4D. `USE_FULL_SCREEN_INTENT` Declaration

- **Qualification:** Calling app (`CallService.buildIncomingNotification` only — never used for chat messages, promotions, or ads).
- **Android 14+ compliance:** Calls `NotificationManager.canUseFullScreenIntent()` before attaching full-screen intent (`CallService.kt:463-469`); falls back gracefully to a high-priority heads-up notification when denied.

---

## 5. Required Hosted Web Pages (Privacy Policy, CSAE, Account Deletion)

Publish these three publicly accessible HTTPS pages (no login required, naming **Flexiyo** and the exact developer name shown on the Play listing):

1. **Privacy Policy** (e.g., `https://flexiyo.kkrx.dev/privacy`)
   - Data collected & purposes (messages, media, voice notes, email, hashed password, device/session metadata, FCM token, search queries sent to KLIPY & iTunes).
   - **Server-Assisted Recovery (default ON)** vs **Strict E2EE Mode (opt-in)** and `ServerKEK` rotation.
   - Third-party processors: Firebase/FCM, Cloudflare Workers/R2, Turso/libSQL, KLIPY API (and ad disclosure if `KlipyAd` remains), Apple iTunes Search API, email provider, WebRTC/TURN relay.
   - Retention & deletion windows (`data_export` 24h gate / 48h purge, `MEDIA_TTL_DAYS`, Reset Account 48h vs Delete Account 30-day grace).
2. **Child Safety Standards / CSAE Policy** (e.g., `https://flexiyo.kkrx.dev/child-safety`)
   - Explicit zero-tolerance policy against Child Sexual Abuse and Exploitation (CSAE) and CSAM.
   - How users report abusive content/users directly **inside the app** (once E2 is wired to backend).
   - Moderation response, NCMEC/law enforcement reporting procedure, and dedicated safety contact email.
3. **Account & Data Deletion Page** (e.g., `https://flexiyo.kkrx.dev/delete-account`)
   - Clear instructions for deleting an account in-app **and** a direct web form/email request flow that permanently deletes the account and associated personal data without reinstalling the app.
   - Explicit distinction between **Reset Account** (48h content wipe) and **Delete Account** (full account + data deletion, 30-day grace).

---

## 6. Safe Compliance Fixes Applied in This Pass

| File | Change Applied |
| --- | --- |
| `android/app/src/main/kotlin/com/flexiyo/flexiyo/CallService.kt` | Added Android 14+ `NotificationManager.canUseFullScreenIntent()` guard before `setFullScreenIntent(...)` so denied permission falls back gracefully to a high-priority heads-up notification. |
| `android/app/src/main/AndroidManifest.xml` | Added `xmlns:tools` and `android:usesCleartextTraffic="false"` with `tools:replace="android:usesCleartextTraffic"` to override `globallydynamic:selfhosted`'s injected `usesCleartextTraffic="true"`. |
| `lib/screens/settings/settings_screen.dart` | Rewrote blanket `"End-to-end encryption is enabled by the client."` subtitle to accurately explain encryption in transit/at rest + optional Strict E2EE Mode. |
| `pubspec.yaml` | Updated package `description` to match Design A encryption model honestly. |
| `web/index.html` & `web/manifest.json` | Rewrote blanket `"end-to-end encrypted conversations"` meta/manifest descriptions to match Design A encryption model honestly. |
| `lib/services/cutout/ai_pack_service.dart` | Replaced silent `onError: (_) {}` on the AI Pack event stream with graceful transition to `AiPackError` when installing. |
