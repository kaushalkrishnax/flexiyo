# Frontend & UI Design Guide

Authoritative rules for `lib/` and `web/`. Read before building screens, sheets, popups, providers, or services.

## 1. Framework & Theme Tokens

- **UI import:** Always import `package:material_ui/material_ui.dart`. **Never** import `package:flutter/material.dart`.
- **Icons:** Use `HugeIcons` / `HugeIcon`.
- **Tokens:** Use `FlexiyoColors`, `FlexiyoSpacing`, `FlexiyoRadius`, `FlexiyoHeight`, `FlexiyoText`, and `FlexiyoMotion` (`lib/core/theme/flexiyo_tokens.dart`). Never hardcode dark hex backgrounds like `Color(0xFF1A1C22)` for shared chrome — always read `Theme.of(context).colorScheme.*`.
- **Spacing:** Prefer `const FlexiyoGap.v(FlexiyoSpacing.s12)` / `.h(...)` over raw `SizedBox(height: 12)`.

## 2. Standard Shared Primitives (Reuse — Don't Rebuild)

| Need | Use | File |
|---|---|---|
| Popups / dialogs | `showAppPopup` + `AppPopup` | `lib/widgets/app_popup.dart` |
| Destructive confirms | `ConfirmPopup.show(...)` (delegates to `showAppPopup`) | `lib/widgets/confirm_popup.dart` |
| Bottom sheets | `showFlexiyoSheet` + `FlexiyoSheetSpec` (`topLeft`/`topCenter`/`topRight`, optional `scrollBuilder`) | `lib/widgets/common/flexiyo_sheet.dart` |
| Top app bar | `FlexiyoAppBar` | `lib/widgets/common/flexiyo_top_bar.dart` |
| Compact action buttons | `FlexiyoActionButton` | `lib/widgets/common/flexiyo_action_button.dart` |
| Selection rows | `FlexiyoOptionRow<T>` + `FlexiyoOptionGroup<T>` | `lib/widgets/common/flexiyo_option_row.dart` |
| Filter chip bars | `FlexiyoFilterBar<T>` | `lib/widgets/common/flexiyo_filter_bar.dart` |
| Loading spinner | `FlexiyoSpinner` | `lib/widgets/common/flexiyo_spinner.dart` |
| Riverpod async UI | `FlexiyoAsyncView<T>` | `lib/widgets/common/flexiyo_async_view.dart` |
| `StatefulWidget` async state | `FlexiyoViewState<T>` + `ViewStateMixin` | `lib/core/view_state.dart` |

- Keep bespoke screens bespoke (Flicks aperture/backdrop, call overlays, chat bubbles, media viewer, image cropper); standardize **only** repeated chrome and interaction patterns.
- Before changing an existing feature's UX (not just wiring/styling), ask the user.

## 3. State & Async Rules

- Avoid parallel `_loading` / `_busy` / `_submitting` / `_error` booleans that allow impossible states; use Riverpod `AsyncValue` + `FlexiyoAsyncView` or `FlexiyoViewState` + `ViewStateMixin`.
- Always check `if (!mounted) return;` after awaits. Capture `ScaffoldMessenger.maybeOf(context)` **before** calling `Navigator.of(context).pop()`.
- Never swallow remote sync errors silently with `catch (_) {}`; expose safe error state and/or log only `e.runtimeType` via `debugPrint`.

## 4. Security & Transport Rules

- **Never** hash or transmit Key Vault passphrases or master keys (e.g., to report endpoints).
- **Logout (`AuthNotifier.invalidateSession`):** Must clear JWT, active profile ID, per-vault keys (`KeyVaultService.clearLocalMasterKey`), user-scoped `SharedPreferences`, decrypted media cache (`clearAllCachedMedia`), `BetaDiagnostics.clear()`, and local DB user data.
- **WebSockets:** Always obtain a short-lived ticket via `ApiService.issueWsTicket()` (`?ticket=`). Never put access JWTs in URLs or logs.
- **Link previews:** Allow only public `http`/`https` hosts (`isPublicHttpUrl`), cap redirects (`maxRedirects: 2`), cache in memory only.
- **Self-updates:** Always verify downloaded APK SHA-256 against the server `digest` before calling `installApk`.
- **Web headers (`web/_headers`):** Maintain `Content-Security-Policy`, `Permissions-Policy`, and `X-Frame-Options: DENY`.
- **Logging:** Zero `print()` calls in `lib/`. Use `debugPrint` with sanitized error types only.
- **Forms/safety:** Do not preselect high-severity reasons (e.g., `csaeCsam`) in report sheets.
