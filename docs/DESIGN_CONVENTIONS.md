# Design Conventions

This document is the source of truth for visual decisions in the Flexiyo Flutter client.
New screens and components should extend the shared tokens and theme rather than introducing one-off colors or spacing values.

Related documents:

- [`UI_PATTERNS.md`](UI_PATTERNS.md) — shell, header, sidebar, popups, profile cards, and overlay anatomy.
- [`architecture.md`](architecture.md) — system components and repository layout.

## 1. Golden rules

1. **Tokens first.** Colors, spacing, radii, typography sizes, and motion durations come from `lib/core/theme/flexiyo_tokens.dart` (re-exported via `lib/core/theme.dart`).
2. **Preserve brand accents.** `FlexiyoColors.primary` (`#D11D89`), `FlexiyoColors.primaryHover` (`#E91E9F`), and `FlexiyoColors.cyan` (`#00B4D8`) are Flexiyo's brand accents. Neutral surfaces use the shared dark/light hierarchy.
3. **One font family.** `AppTheme` applies Plus Jakarta Sans across the `TextTheme` once in `lib/core/theme/flexiyo_theme.dart`.
4. **Width decides layout.** Responsive split-pane behavior in `ResponsiveChatsShell` uses `LayoutBuilder` constraints rather than platform checks.
5. **No overflow at narrow widths.** Rows with user-generated text (`username`, bio, preview) must wrap with `Expanded` / `Flexible` and `TextOverflow.ellipsis`.

## 2. Token architecture

| Concern | Class | File | Notes |
|---|---|---|---|
| Brand & surface palette | `FlexiyoColors` | `lib/core/theme/flexiyo_tokens.dart` | Dark (`bgDark*`) and light (`bgLight*`) surface layers, borders, text roles, semantic error, brand accents |
| Corner radii | `FlexiyoRadius` | `lib/core/theme/flexiyo_tokens.dart` | `xs` (`4`) through `xl2` (`28`), plus `full` (`100`) |
| Spacing scale | `FlexiyoSpacing` | `lib/core/theme/flexiyo_tokens.dart` | `s2` (`2`) through `s32` (`32`) |
| Type sizes | `FlexiyoText` | `lib/core/theme/flexiyo_tokens.dart` | `size2xs` (`12`) through `sizeXl` (`22`) |
| Motion | `FlexiyoMotion` | `lib/core/theme/flexiyo_tokens.dart` | `popup` (`180ms`), `keyboard` (`180ms`), `easeOut` |
| Material 3 theme | `AppTheme` | `lib/core/theme/flexiyo_theme.dart` | Shared `_buildTheme` builder for `lightTheme` and `darkTheme`, plus chat bubble shapes |

## 3. Surface & border hierarchy

| Role | Dark | Light |
|---|---|---|
| Scaffold / canvas | `#0B0D10` (`bgDark`) | `#F8FAFC` (`bgLight`) |
| Cards, sheets, popups | `#111419` (`bgDarkSurface`) | `#FFFFFF` (`bgLightSurface`) |
| Inputs, secondary tiles | `#171A1F` (`bgDarkPrimary`) | `#F1F5F9` (`bgLightPrimary`) |
| Elevated dialogs / menus | `#1E2228` (`bgDarkElevated`) | `#E2E8F0` (`bgLightElevated`) |
| Hover / pressed | `#262B32` (`bgDarkHover`) | `#CBD5E1` (`bgLightHover`) |
| Subtle sidebar divider | `#262B32` | `#DDE3EA` |
| Glass nav bar | `rgba(28,28,30,0.56)` dark; `rgba(247,247,250,0.64)` light | |
| Glass nav border | `rgba(255,255,255,0.14)` dark; `rgba(255,255,255,0.75)` light | |
| Glass nav outer stroke | `rgba(0,0,0,0.35)` dark; `rgba(0,0,0,0.06)` light | |
| Active pill color | `rgba(255,255,255,0.12)` dark; `rgba(0,0,0,0.07)` light | |
| Active text color | `white` dark; `black` light | |
| Inactive text color | `rgba(255,255,255,0.56)` dark; `rgba(0,0,0,0.52)` light | |

## 4. Navigation

The app uses a 3-tab bottom navigation bar inside `MainShell`:

| Tab | Icon | Route |
|---|---|---|
| **Chats** | Chat01 | `/chats` |
| **Search** | Search01 | `/search` |
| **Profile** | User | `/:username` (or `/profile` when authenticated) |

Settings is reached via the Profile context menu, not a nav tab.

## 5. Profile card

- Glass card over banner edge, `104px` avatar centered on banner bottom
- Dark/light frosted glass aesthetic
- Own profile: Share profile link, Copy QR code, Edit avatar, Add avatar
- Other profile: Follow / Following / Requested, Message, Share QR code, Copy link
- Paginated follow lists via `FollowListSheet` (followers, following, mates)
- Suggested profiles horizontal cards + `SuggestedForYouScreen`
- No `Posts` section

## 6. Popups, Dialogs & Sheets

- **Standard popups (`AppPopup` / `showAppPopup`)**: Defined in `lib/widgets/app_popup.dart` (modeled after `kritha_size_demo`'s `CreatePopup`). Uses `showGeneralDialog` with fade + scale (`0.97 -> 1.0`), keyboard `viewInsets` `AnimatedPadding`, `maxHeight: 0.86 * viewport`, header (`leading`, `title`, optional `subtitle`, close `IconButton`), `Flexible(child: ...)`, and `footer` or wrapped `actions`.
- **Two-action destructive confirmations (`ConfirmPopup`)**: Defined in `lib/widgets/confirm_popup.dart` (`260 px` max width, stacked confirm/cancel rows with hairline dividers).
- **Context menus (`showFlexiyoContextMenu`)**: Defined in `lib/widgets/context_menu.dart` for anchored popovers (chat actions, profile menu, avatar account menu, message long-press).
- **Profile switcher (`ProfileSwitcherSheet`)**: Defined in `lib/widgets/profile/profile_switcher_sheet.dart` without horizontal divider lines between the list and `Create Profile`.
- **Follow request sheet (`FollowRequestsScreen`)**: Grouped into `Today`, `Yesterday`, and `Earlier` sections by `createdAt`, with `Accept` and `Decline` buttons per row.
- **Suggested profiles (`SuggestedForYouScreen`)**: Horizontal scroll cards, up to 10 suggestions, pagination on scroll.

## 7. Media & avatars

- Profile avatars: rounded, `104px` (display), client-resolved via `UserAvatar` across inbox, top bars, notes rail, and message bubbles
- Banner images: `3:1` ratio, WebP croppers, moderated by Workers AI within 100 Neurons/day budget, stored in R2
- Media viewer: `FLAG_SECURE` for view-limited, `FLAG_SECURE` disabled for unlimited; download toggle for unlimited media
- ETag / 304 for media edge-caching; `Cache-Control: public, max-age=31536000, immutable` for unlimited
- View-limited media: `Cache-Control: private, no-store`
- Stickers/GIFs: Exact Klipy dimensions + watermark skeleton; EdgeSAM cutouts
- Apple Music: `FYMUS` vinyl cards, 20-track LRU cache