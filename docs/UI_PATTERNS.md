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
- **Two-action destructive confirmations (`ConfirmPopup`)**: Defined in `lib/widgets/confirm_popup.dart` (`260 px` max width, stacked confirm/cancel rows with hairline dividers).
- **Context menus (`showFlexiyoContextMenu`)**: Defined in `lib/widgets/context_menu.dart` for anchored popovers (chat actions, profile menu, avatar account menu, message long-press).
- **Profile switcher (`ProfileSwitcherSheet`)**: Defined in `lib/widgets/profile/profile_switcher_sheet.dart` without horizontal divider lines between the list and `Create Profile`.

## 4. Profile, Privacy & Requests

- **Settings -> Profile (`lib/screens/settings/settings_screen.dart`)**:
  - `Profile type` dropdown (`User`, `Creator`, `Business`, defaulted to `User`).
  - `Private Account` toggle (default `false`; requires followers before others can send message requests).
- **Profile screen (`lib/screens/profile/profile_screen.dart`)**:
  - Glass profile card centered over the banner edge with `104 px` avatar, `Posts` / `Followers` / `Following` stats, `Follow` / `Requested` / `Follow Back` / `Following` + `Message` actions.
- **Follow Requests (`lib/screens/profile/follow_requests_screen.dart`)**:
  - Grouped into `Today`, `Yesterday`, and `Earlier` sections by `createdAt`, with `Accept` and `Decline` buttons per row.
- **Message Requests (`lib/screens/chats/message_requests_screen.dart` & `ConversationScreen`)**:
  - Uses `Accept` and `Decline` actions backed by `pending_requests`.
