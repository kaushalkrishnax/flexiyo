# UI Patterns

This document describes how Flexiyo's surfaces, navigation, popups, and request flows are composed.
It pairs with [`DESIGN_CONVENTIONS.md`](DESIGN_CONVENTIONS.md).

## 1. Responsive Shell & Sidebar

`ResponsiveChatsShell` (`lib/screens/chats/responsive_chats_shell.dart`) adapts by available width:

- **Wide screens** (`remainingWidth >= 420 px`): Docked `ChatsScreen` sidebar on the left (`(maxWidth * 0.36).clamp(320.0, 420.0)`) separated by a `1 px` subtle grey `VerticalDivider` (`#262B32` dark / `#DDE3EA` light), with `ChatScreen` or `_EmptyChatPane` on the right.
- **Compact screens**: Single-pane navigation between `ChatsScreen` and `ChatScreen`.

## 2. Inbox Header & Account Menu

`ChatsScreen` (`lib/screens/chats/chats_screen.dart`) places the `Flexiyo` title + version badge on the left and the active profile's `UserAvatar` on the extreme right. Tapping the avatar opens `showFlexiyoContextMenu` (`lib/widgets/context_menu.dart`) aligned to the right with:

1. `My profile` (`HugeIcons.strokeRoundedUser`) -> `/:username`
2. `Follow requests` (`HugeIcons.strokeRoundedUserLove01`) -> `/follow-requests`
3. `Settings` (`HugeIcons.strokeRoundedSettings01`) -> `/settings`

## 3. Popups, Dialogs & Sheets

- **Standard popups (`AppPopup` / `showAppPopup`)**: Defined in `lib/widgets/app_popup.dart` (modeled after `kritha_size_demo`'s `CreatePopup`). Uses `showGeneralDialog` with fade + scale (`0.97 -> 1.0`), keyboard `viewInsets` `AnimatedPadding`, `maxHeight: 0.86 * viewport`, header (`leading`, `title`, optional `subtitle`, close `IconButton`), `Flexible(child: ...)`, and `footer` or wrapped `actions`.
- **Two-action destructive confirmations (`ConfirmPopup`)**: Defined in `lib/widgets/confirm_popup.dart` (`260 px` max width, stacked confirm/cancel rows with hairline dividers, delegating presentation to `showAppPopup`).
- **Standard bottom sheets (`showFlexiyoSheet`)**: Defined in `lib/widgets/common/flexiyo_sheet.dart` with `FlexiyoSheetHeight`, `FlexiyoSheetSpec`, optional `scrollBuilder` for `DraggableScrollableSheet`, centralized surface, handle, radius, safe-area, and keyboard inset handling. Used by `follow_list_sheet`, `forward_sheet`, `invite_to_call_sheet`, `profile_switcher_sheet`, and `share_with_audience_sheet`.
- **Shared layout & state primitives (`lib/widgets/common/`, `lib/core/view_state.dart`)**: `FlexiyoGap`, `FlexiyoOptionRow`/`FlexiyoOptionGroup`, `FlexiyoFilterBar`, `FlexiyoAsyncView`, and `FlexiyoViewState` + `ViewStateMixin`.
- **Reports tracking (`lib/screens/settings/reports_screen.dart` & `lib/widgets/safety/report_sheet.dart`)**: Order-tracking style `/settings/reports` screen with summary tiles, `FlexiyoFilterBar`, status stepper `AppPopup` (`Submitted` → `Under Review` → `Action Taken` → `Resolved`), and `AppPopup`-based report submission sheet requiring explicit reason selection.
- **Context menus (`showFlexiyoContextMenu`)**: Defined in `lib/widgets/context_menu.dart` for anchored popovers (chat actions, profile menu, avatar account menu, message long-press).
- **Profile switcher (`ProfileSwitcherSheet`)**: Defined in `lib/widgets/profile/profile_switcher_sheet.dart` without horizontal divider lines between the list and `Create Profile`.
- **Follow request sheet (`FollowRequestsScreen`)**: Grouped into `Today`, `Yesterday`, and `Earlier` sections by `createdAt`, with `Accept` and `Decline` buttons per row.
- **Suggested profiles (`SuggestedForYouScreen`)**: Horizontal scroll cards, up to 10 suggestions, pagination on scroll.

## 4. Profile, Privacy & Requests

- **Settings -> Profile (`lib/screens/settings/settings_screen.dart`)**:
  - `Profile type` dropdown (`User`, `Creator`, `Business`, defaulted to `User`).
  - `Private Account` toggle (default `false`; requires followers before others can send message requests).
- **Profile screen (`lib/screens/profile/profile_screen.dart`)**:
  - Glass profile card centered over the banner edge with `104 px` avatar
  - Own profile actions: Share profile link, Copy QR code, Edit avatar, Add avatar
  - Other profile actions: Follow / Following / Requested, Message, Share QR code, Copy link
  - No `Posts` stat/section
  - Paginated follow lists via `FollowListSheet` (followers, following, mates)
  - Suggested profiles horizontal cards + `SuggestedForYouScreen`
  - Login prompts for unauthenticated viewers
  - Context menu (About profile, Remove follower, Copy URL, Share, Restrict, Block, Report)
- **Follow Requests (`lib/screens/profile/follow_requests_screen.dart`)**:
  - Grouped into `Today`, `Yesterday`, and `Earlier` sections by `createdAt`, with `Accept` and `Decline` buttons per row.
- **Message Requests (`lib/screens/chats/message_requests_screen.dart` & `ConversationScreen`)**:
  - Uses `Accept` and `Decline` actions backed by `pending_requests`.

## 5. Settings Screen

- **Flexiyo Accounts (auth only)**: Manage Emails, Manage Profiles with quota, Display Name, DOB, Change Password OTP, Download My Data, Reset Account Data (15-day / Cancel), Delete Account (30-day / Cancel), Where You're Logged In (active sessions with current chip/revoke)
- **Privacy**: Notifications audience dropdown (`Everyone` / `Followers` / `Disabled`), data export/deletion controls
- **Linked devices / Pair device (unauth)**: QR scan flow, list active sessions, revoke device
- **Appearance**: Theme (light/dark/system), motion settings
- **Profile type/Private Account**: Profile type dropdown, private account toggle
- **Notifications**: Audience dropdowns (matching push_recieve/push_show_content)
- **Storage**: Check storage usage, delete cutout packs
- **Check for updates**
- **Log out**

Unauthenticated can open `/settings` and `/settings/devices/scan`.

## 6. Media & Links

- **Shared Media grid** in `ChatInfoScreen`: 3-column photo grid opening in `MediaViewerScreen`
- **Shared Links** (`FYLNK:`): OG metadata cards above bubbles, persistent cache, external-link confirmation dialog
- **Media viewer**: Sender header, download toggle (unlimited only), `FLAG_SECURE` for view-limited, view ping `POST /api/media/:id/viewed`
- **EdgeSAM cutouts**: AI-pipeline generated, stored in R2, AI neuron budget 100/day
- **Apple Music `FYMUS` vinyl cards**: 20-track LRU cache, dominant-color mini-player