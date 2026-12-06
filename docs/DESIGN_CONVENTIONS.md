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
| --- | --- | --- | --- |
| Brand & surface palette | `FlexiyoColors` | `lib/core/theme/flexiyo_tokens.dart` | Dark (`bgDark*`) and light (`bgLight*`) surface layers, borders, text roles, semantic error, brand accents |
| Corner radii | `FlexiyoRadius` | `lib/core/theme/flexiyo_tokens.dart` | `xs` (`4`) through `xl2` (`28`), plus `full` (`100`) |
| Spacing scale | `FlexiyoSpacing` | `lib/core/theme/flexiyo_tokens.dart` | `s2` (`2`) through `s32` (`32`) |
| Type sizes | `FlexiyoText` | `lib/core/theme/flexiyo_tokens.dart` | `size2xs` (`12`) through `sizeXl` (`22`) |
| Motion | `FlexiyoMotion` | `lib/core/theme/flexiyo_tokens.dart` | `popup` (`180ms`), `keyboard` (`180ms`), `easeOut` |
| Material 3 theme | `AppTheme` | `lib/core/theme/flexiyo_theme.dart` | Shared `_buildTheme` builder for `lightTheme` and `darkTheme`, plus chat bubble shapes |

## 3. Surface & border hierarchy

| Role | Dark | Light |
| --- | --- | --- |
| Scaffold / canvas | `#0B0D10` (`bgDark`) | `#F8FAFC` (`bgLight`) |
| Cards, sheets, popups | `#111419` (`bgDarkSurface`) | `#FFFFFF` (`bgLightSurface`) |
| Inputs, secondary tiles | `#171A1F` (`bgDarkPrimary`) | `#F1F5F9` (`bgLightPrimary`) |
| Elevated dialogs / menus | `#1E2228` (`bgDarkElevated`) | `#E2E8F0` (`bgLightElevated`) |
| Hover / pressed | `#262B32` (`bgDarkHover`) | `#CBD5E1` (`bgLightHover`) |
| Subtle sidebar divider | `#262B32` | `#DDE3EA` |
