---
name: JT808 Simulator
description: Reference-led native simulator workbench with neutral inset navigation and grouped settings.
colors:
  primary-light: "#204BC3"
  primary-dark: "#2F73D9"
  workspace-dark: "#121212"
  panel-dark: "#1F1F1F"
  selection-dark: "#2A2A2A"
  divider-dark: "#2C2C2C"
  text-dark: "#ECECEC"
  secondary-text-dark: "#B0B0B0"
  workspace-light: "#F3F4F5"
  panel-light: "#FFFFFF"
typography:
  page-title:
    fontFamily: IBM Plex Sans
    fontSize: 24px
    fontWeight: 600
    lineHeight: 1.25
  body:
    fontFamily: IBM Plex Sans
    fontSize: 13px
    lineHeight: 1.45
rounded:
  card: 12px
  input: 6px
spacing:
  inline: 4px
  control: 8px
  group: 12px
  panel: 16px
---

# Design system — flutter_jtt808_simulator

This file documents the shared design conventions, including the reference-led simulator update. Consult it before changing UI code.

---

## Theme overview

- **Preset:** `material3`
- **Material 3:** Primary app chrome uses Material 3 theming in `lib/src/theme/theme.dart`.
- **Dark mode:** Light and dark themes are supported; app can follow system brightness. Use semantic colors — do not branch on brightness in widgets for basic surfaces.
- **Customization:** Global `ThemeData` lives in `lib/src/theme/theme.dart` — avoid one-off `ThemeData` overrides in feature widgets.

- **Seed color:** `#204bc3` (used to derive `ColorScheme` via `ColorScheme.fromSeed` where applicable).

---

## Color system

- Use `context.colors` (`ColorScheme`) for standard Material roles: `primary`, `onPrimary`, `secondary`, `surface`, `onSurface`, `error`, etc.
- Use `context.appColors` for semantic extensions: `success`, `warning`, `info`, and their `on*` / container variants (see `lib/src/theme/color_schemes.dart`).
- Definitions: `lib/src/theme/color_schemes.dart`, applied through `lib/src/theme/theme.dart`.
- **Do not** hardcode hex colors in widgets — use theme roles or `appColors`.

---

## Typography

- Use `context.textTheme` (alias `context.typography`) for all text styles.
- Roles follow Material 3: `display*`, `headline*`, `title*`, `body*`, `label*`.
- IBM Plex Sans is bundled for UI text. `chinese_font_library` supplies the system Chinese fallback chain, with Microsoft YaHei first on Windows. Windows body and small-label roles use weight 500; other platforms retain weight 400. Material and all shadcn roles share the fallback chain. Flutter maps `fontWeight` to variable-font axes automatically; do not pin a `wght` variation on base styles, because later `copyWith(fontWeight: ...)` must remain effective. Fonts load locally without runtime downloads. IBM Plex Mono remains reserved for protocol identifiers and HEX. Both bundled font families and their SIL Open Font License live under `assets/fonts/`.

---

## Spacing, borders, motion

Import tokens via `package:flutter_jtt808_simulator/src/theme/theme_constants.dart`.

| Token class | Purpose |
|-------------|---------|
| `AppSpacing` | Padding, gaps (`xxs` … `xxxl`, plus `pagePadding`, `itemGap`, `cardPadding`) |
| `AppBorders` | Border radii (`xs` … `xl`, `button`, `card`, `input`, `dialog`, …) |
| `AppShadows` | Elevation shadows (`none`, `subtle`, `card`, `elevated`, `modal`) |
| `AppDurations` | Animation durations (`fast`, `normal`, `medium`, `slow`, …) |
| `AppCurves` | Standard curves (`standard`, `emphasized`, `pageEnter`, …) |

**Rules**

- Do not use magic numbers for padding — use `AppSpacing`.
- Do not use inline `BorderRadius.circular(n)` — use `AppBorders`.
- Prefer Material 3 tonal elevation on `Card` / `Surface` — custom shadows only via `AppShadows`.

---

## Responsive scaling (ScreenUtil)

- `ScreenUtilInit` is already applied in the app wrapper — do not add another.
- Design size baseline: **390×844**.
- This is a native operations tool: ScreenUtil scaling is disabled in `ScreenUtilWrapper` so `.w`, `.h`, `.r`, `.sp` stay logical-pixel sized on desktop and mobile. Adapt columns/navigation by available width; retain operating-system text scaling for accessibility.
- Existing spacing tokens and component APIs remain the source of truth; do not add per-screen scale overrides.

---

## Context extensions

Defined in `lib/src/extensions/context_extension.dart`:

| Member | Use |
|--------|-----|
| `context.colors` | `ColorScheme` |
| `context.textTheme` / `context.typography` | Text styles |
| `context.appColors` | Semantic success/warning/info |
| `context.designTokens` | Theme extension tokens |
| `context.isDarkMode` | Brightness check |
| `context.width` / `context.height` | Screen size |

Prefer these shortcuts over repeating `Theme.of(context)` in widgets.

---

## Component conventions

- Reusable widgets belong in `lib/src/shared/widgets/`.
- Default style parameters to theme values, not hardcoded colors.
- Widget file names match the widget class (`primary_button.dart` → `PrimaryButton`).
- Do not read theme inside `const` constructors.

### Dark mode checklist

- No raw `Colors.white` / `Colors.black` for surfaces — use `colorScheme` roles.
- Verify new screens in both light and dark theme.

---

## Localization

- User-visible strings use `easy_localization` — files in `assets/translations/`.
- Do not hardcode display strings in widgets.
- Add keys to JSON translation files, then run the generate command in **SETUP.md**.
- Use interpolation in JSON — do not concatenate translated strings in Dart.

---

## Do / Don't

**Do**

- `context.colors` / `context.appColors` for color
- `context.textTheme` for typography
- `AppSpacing`, `AppBorders`, `AppShadows`, `AppDurations`, `AppCurves` for layout and motion
- Direct `shadcn_ui` components and business-specific compositions for consistent UX

---

## UI component library

Interactive simulator UI uses `package:shadcn_ui/shadcn_ui.dart` directly.

- Use the library's `ShadButton`, `ShadCard`, form fields, dialogs, toasts and other components without a mirrored `App*` / `ShadApp*` API.
- The redundant `shared/widgets/ui` kit and component gallery have been removed. Do not recreate them or add Dialog wrappers/aliases.
- Shared theme integration lives in `lib/src/theme/shad_theme.dart`: `buildShadLightTheme` / `buildShadDarkTheme` preserve the Material color and typography mapping.
- Reusable simulator compositions and business behavior live under `features/simulator/presentation/widgets`. Cross-feature widgets belong in `shared/widgets`, for example the native desktop window frame.
- Feedback uses `ShadToaster` / `ShadToast`; shared operations without a widget context use `showGlobalToast`, which delegates to the same library components.
- The only application route is the local simulator. Login, registration, onboarding, the placeholder home page and their mock-account state are outside the product and have been removed.

### Design tokens (required)

```dart
AppSpacing.md
AppBorders.card
AppShadows.elevated
AppDurations.normal
AppCurves.standard
context.colors.primary
context.appColors.success
context.textTheme.titleMedium
context.designTokens.paddingMedium
```

**Never** hardcode hex colors or magic spacing numbers in feature UI.

---

**Don't**

- Hardcode hex colors or arbitrary font families in widgets
- Magic padding/radius numbers
- Duplicate theme definitions per screen
- Bypass design tokens for one-off “quick” UI

For agent workflows and architecture boundaries, see **[AGENTS.md](AGENTS.md)**.

## Simulator operating interface

The simulator applies the Impeccable Operate and Taste app-screen guidance to the existing blue Material/shadcn system. This is a technical tool, not a marketing page: use real terminal objects, true zero states, clear units, fixed logical control sizes and native feedback.

- Native desktop platforms always retain labelled desktop navigation. Startup size and native minimum size are both 1100×720; a narrow resize callback never switches desktop into phone navigation. Android/iOS layouts can use a navigation rail at tablet widths and a bottom bar on phones.
- Compact operating density: 16px page gutters and card bodies, 12px panel/form gaps and card-header vertical padding, 8px control padding, 4px inline gaps. Page headings use 24px `headlineLarge`; panel headings use 14px `titleMedium`. Body type and system text scaling remain unchanged. Desktop actions stay compact; mobile retains larger touch targets.
- Labelled desktop navigation occupies 248px, with an inset rounded sidebar panel, 40px navigation rows and left-aligned labels. Frequent inspection pages appear first, followed by configuration and settings groups; settings stays near the top instead of being separated by a full-height spacer. App identity and local-save feedback sit in the footer; Windows retains app identity in the caption only. Tablet navigation uses a 72px icon rail. Navigation uses the original multi-part, gradient Microsoft Fluent Color SVG artwork under `assets/icons/navigation/`, without color filters/mappers, at 20px on the sidebar/rail and 22px on the phone bottom bar. The source version and MIT notice live beside the assets in `SOURCE.md` and `LICENSE`. Selection and hover remain neutral, with selected semantics. The right workspace is unframed: no enclosing rounded sheet or border. The macOS invisible drag strip and Windows/Linux caption remain 32px high; native traffic lights remain intact. On all desktop platforms, the right-hand page viewport extends behind the caption: its initial scroll padding includes the 32px inset, while a fixed 48px canvas-color gradient fades scrolled content into the title area without a hard clipping edge. The fade is non-interactive and remains behind dialogs; the sidebar, loading/recovery views and save-error banner retain their safe inset. Windows/Linux keep their app title, caption controls and native resize hit regions above the page; mobile safe-area behavior is unchanged. Debug settings retain the session-only macOS/Windows chrome preview.
- Phone navigation has five bottom destinations: Console, Terminals, Routes, Tasks and Logs. Settings moves to a 44×44 action to the right of the app title, using the same 22px Fluent artwork, accessible label and selected semantics. Opening Settings clears bottom-tab selection; each bottom destination remains directly reachable. Sidebar and rail retain all six destinations.
- Routes and Tasks are independent navigation destinations in the configuration group, labelled “线路” and “任务” in compact navigation and “线路管理” and “任务管理” as Chinese page titles. Routes owns the route list, map preview and WGS84 CSV import/export; Tasks owns the task list, playback progress and run controls. Do not place the two management pages side by side in one workspace. In short windows, the sidebar navigation scrolls while the app identity and save-status footer remain fixed. The console's “管理任务” action opens Tasks. When task dependencies are missing, provide direct actions to Terminals or Routes as needed. Routes retains `location_ripple_24_color.svg`; Tasks uses the original Microsoft Fluent Color `clipboard_task_24_color.svg` artwork.
- Routes and Tasks borrow Magpie's compact hierarchy: identity and linked objects precede secondary details, with stable action placement. Both management pages use a responsive `Wrap` of independent cards, with card width and cards per row calculated from available width. Cards are capped at 480px, use a 300px minimum width to determine how many fit, and take their content height. Within each card, the route-map thumbnail stays on the left and information on the right; do not form a grid inside the card. Route cards show the name, point count, distance and linked-task count. Route edit/delete actions sit in a divided card footer as labeled buttons. Search filters the visible cards by name. Clicking a route thumbnail opens its full map in a viewport-bounded dialog with its name, coordinate system, basemap control and CSV copy action. Clicking a task thumbnail opens its linked route in the map dialog. Thumbnails follow the saved basemap preference and fall back to the same coordinate plot. Each card is one surface; the footer is integrated with a top divider. Cards show only the map and route metadata; basemap attribution, routing-source credit and map-error links appear in the full preview dialog. Map interaction is reserved for the dialog. No full map remains below the route cards. Tasks keeps playback state and progress visible beside the thumbnail; playback, details and task actions sit in the card footer as labeled buttons. Playback controls contain labels without icons. Mileage, loop mode and terminal connection state can be expanded on demand. Search covers task, terminal and route names, and playback-state filtering remains available. Filtering never mutates workspace data or playback. References: [Magpie GUI source](https://github.com/yetone/magpie/tree/18c3976234b322e68a52cf092b1ea4ebffc23b38/internal/gui/assets), [shadcn/ui Card image and footer-action composition](https://ui.shadcn.com/docs/components/base/card).
- Management-page verification (2026-11-01, Flutter 3.47.8): static analysis and all 255 tests passed. Eight added regressions cover route-search selection/preview consistency, task/terminal/route search, state-filter intersections and reset, and details expansion with playback controls still reachable at 390px and 1100px. Eleven inspected widget renders in `.impeccable/review/magpie-*.png` cover both pages in Chinese at 1100×720/390×844 in light/dark, English desktop light, and an expanded task in desktop dark. Preview fixtures contain completed/paused/stopped tasks; no network sessions or real workspace writes are started. These are component previews, not native-window screenshots.
- Route-card verification (2026-11-02, Flutter 3.47.8): static analysis and all 259 tests passed. Routes now opens full previews only from its thumbnail cards; tests distinguish thumbnail and dialog maps, cover responsive placement and search, retain running/paused edit and deletion guards, and exercise basemap configuration, retry and coordinate conversion inside the dialog. Long map-source links wrap within narrow cards. Seven inspected component previews under `.impeccable/review/route-cards-*.png` cover Chinese desktop/phone in light/dark, both dialog sizes and an English desktop card with OSRM attribution. Preview fixtures use three different coordinate paths with the online basemap disabled and no real workspace writes.
- Card footer layout verification (2026-11-02, Flutter 3.47.8): static analysis and all 269 tests passed. Responsive regressions confirm route/task thumbnails and information side by side, one card per row, and actions below card content. Task thumbnails open the linked route preview; playback controls remain reachable in the footer.
- Compact-card verification (2026-11-02, Flutter 3.47.8): dependency resolution, static analysis and all 269 tests passed after limiting route/task cards to 480px and replacing footer icons with labeled buttons. Regression assertions check desktop width and icon-free footers. Route actions wrap on narrow screens; task menus size to their translated labels so English actions do not overflow.
- Desktop content spans the available workspace up to 1200px. Grouped settings and simulator sections use 12px-radius `ShadCard` surfaces with a one-pixel divider below the header, 16px horizontal padding and no shadows. Basemap and routing forms keep their existing validation/save semantics, with their own save action in the card header. Console counters use real values in a single divided strip (four columns on desktop, two on narrow screens); no analytics charts or synthetic traffic are added.
- Form grids use at most the number of actual fields. Logs grow from their real record count rather than reserving a fixed-height empty region. Empty-state actions sit directly below their explanation at all widths; terminal management uses its header action only after records exist.
- Packet detail dialogs adapt to HEX length: compact 440px, medium 560px, large 680px, bounded by the viewport. Labels stay in a nearby 112px column, and display HEX uses 16 bytes per line in IBM Plex Mono. Copy actions preserve the original HEX and JSON data.
- Entering logs inherits the current terminal. An explicit All selection survives ordinary log refreshes. Changing the filter to a specific terminal updates the current terminal and send target; changing the send terminal also updates the log scope.
- Business dialogs follow `shadcn_ui`'s shipped `example/lib/pages/dialog.dart`: call `showShadDialog`, then return `ShadDialog` or `ShadDialog.alert` directly. Use the library's `title`, `description`, `child` and `actions` slots, default padding/gaps, default `large`/`muted` header styles, and regular `ShadButton` footer variants. Keep IBM Plex fonts and semantic app colors. Do not add project-specific Dialog/View wrappers, hand-built title bars or per-dialog visual overrides. Pin both title and description so the library scrolls only the content; actions retain their default fixed behavior. Edit dialogs use `ShadIconButton` with the library's default size, position, colors and hover appearance, but use `maybePop` so their independent `SimEditGuard` protects drafts. Desktop themes disable the dialog's internal SafeArea because the caption's page inset must not be repeated inside the centered modal; mobile platforms retain the library safe-area behavior. Packet details keep their content-based widths and two copy actions, using the library's X rather than a redundant third footer button.
- The route editor uses a viewport-bounded 1040px dialog and a single full-width planning map at every screen size. A floating toolbar inside the map contains playback speed, waypoint access and explicit planning/cancellation. Coordinate entry and ordered waypoint editing live in an initially closed, height-bounded scrollable popover; selecting a map marker keeps the map available for the replacement click. Camera fitting reserves space for the toolbar, and the fit action sits at the lower right. Planning status and provider details follow the map. CSV editing and its valid preview stack vertically; no empty preview is inserted. Do not restore left-control/right-map splits. The library dialog keeps title/description/actions pinned and owns the body scroll; its supported `scrollPadding` reserves a 16px end gutter so map gestures and form fields stay clear of the scrollbar. Default dialog outer padding, header styling and action variants remain unchanged.
- Terminal, route, task and workspace-import drafts are protected on Cancel, the dialog close button, Escape and the modal barrier. Prompt only when current values differ from their original values. While saving, closing is disabled; a successful save exits directly without a discard prompt.
- Dark mode follows the supplied reference's neutral charcoal hierarchy: window/workspace `#121212`, sidebar/cards `#1F1F1F`, selected navigation `#2A2A2A`, divider `#2C2C2C`. Primary filled actions map through both Material and shadcn to blue (`#204BC3` light / `#2F73D9` dark) with white text. Secondary/outline and ghost controls use neutral foregrounds; dark links use the lighter semantic `info` role so small blue text remains readable. Shadcn `secondary` and `accent` continue mapping to neutral surface-container roles, not colored Material secondary/tertiary roles. Connection and error colors remain semantic. Light mode uses a single `surface` canvas (`#F3F4F5`) across window chrome and workspace, with white `surfaceContainerLow` sidebar/cards; `surfaceContainerLowest` remains white for inputs/popovers rather than painting a separate workspace slab. `ShadSwitch` explicitly maps its thumb to white `onPrimary`, its checked track to `primary`, and its unchecked track to `outline`, instead of inheriting the dark canvas as its thumb.
- Reusable simulator UI lives in `features/simulator/presentation/widgets`. Interactive components use `shadcn_ui`: `ShadButton`, `ShadCard`, `ShadInputFormField`, `ShadSelectFormField`, `ShadDialog`, `ShadAlert`, `ShadToast`, `ShadAccordion`, `ShadCheckbox`, `ShadSwitch` and `ShadProgress`. Use shared spacing/radii and compact dimensions; preserve Flutter's `Form` validation infrastructure without falling back to Material-styled fields or buttons. Text fields carry distinct PageStorage keys.
- The console is scoped to one terminal. Connection controls precede location, task and recent messages; editing is progressive disclosure. Task-controlled movement fields are locked while alarm/status flags remain editable.
- Defaults are illustrative and unsaved until the operator creates a terminal. The production workspace starts empty, with no auto-connect or fake data.
- Theme-correction verification (2026-10-30): all 209 tests passed with seed `20261030`; two added regressions inspect shared canvas colors and actual on/off switch decorations in both themes. Four inspected desktop widget renders at `.impeccable/review/theme-fix-{light,dark}-{on,off}.png` supersede the earlier palette evidence; the white workspace slab and dark switch thumb are fixed. Temporary capture code was removed. Static analysis passed.
- Reference-update verification (2026-10-30, Flutter 3.47.8): all 207 tests passed with randomized seed `20261030`. New regressions cover sidebar geometry, settings-card header actions, real zero counts, primary text contrast, and neutral secondary/ghost colors. Existing navigation-artwork, multilingual layouts, forms, dialogs, drafts, persistence, protocol and map regressions remain passing. Eight valid widget-rendering previews under `.impeccable/review/` cover console/settings × light/dark × 1100×720/390×844 with bundled fonts, Chinese fallback, icon fonts and decoded app assets; these are not native system-window screenshots. The temporary rendering code was removed. Static analysis and the macOS Debug build passed; the live native app hot-reloaded with no reported runtime errors. This does not imply physical iOS/Android tests, a Windows/Linux native build, enlarged-system-text testing or a screen-reader audit. Historical notes remain in `docs/VERIFICATION.md` and `docs/SESSION_HANDOFF.md`.
