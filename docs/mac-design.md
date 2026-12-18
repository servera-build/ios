# The Mac app's design

**Native Mac structure and behaviour, the dashboard's visual language** (the owner, 2026-12-18).
The Mac app is built as a Mac app: a sidebar, the unified toolbar, menu-bar menus, context menus,
popovers, sheets and alerts, shortcuts, several windows, drag and hover. What it looks like comes
from the web dashboard (`web/` in servera-build/servera): its colours, type scale and weights,
spacing, radii, hairlines, control sizes and selected state. Where a native control's default
clashes with that, it is customised rather than replaced. It does not copy the dashboard's layout.
The iPhone app keeps its own sizes (`Shared/Theme.swift`) and never uses what is described here.

## One source for the tokens

`scripts/sync-design-tokens.py ../servera` reads the dashboard's `web/src/index.css` and the control
sizes its components use (Button, IconButton, Input, Tabs, Badge, Switch) and writes
`Mac/Design/Tokens.generated.swift`: colours for light and dark, the type scale, radii, Tailwind's
spacing steps, shadows as CSS box-shadow layers, control heights and motion. One CSS pixel is one
point. Run it whenever the dashboard's tokens change and commit its output with it; never edit the
generated file.

`scripts/sync-icons.py ../servera` does the same for icons: every lucide icon the dashboard imports
(plus a few the Mac's own menus need) becomes `Mac/Design/Icons.generated.swift`. `DSIcon` draws them
on lucide's 24-unit grid with round caps, the stroke scaling with the size as an SVG does, in a
square frame of their size, so labels beside icons start on one line. SF Symbols are not used where
the dashboard has an icon.

## Text

`.ds(size, weight, design:, leading:, tracking:)` sets text as the dashboard does: the system font
at a size from `DS.Text`, the page's letter-spacing (-0.005em, headings -0.015em) and the CSS line
box (`size × line-height`, 1.45 unless the dashboard says tight, snug, relaxed or none). Where the box
is shorter than the font's own line, the glyphs stay centred, as in CSS. The app turns font smoothing
off (`AppleFontSmoothing` 0), as the dashboard's `-webkit-font-smoothing: antialiased` does, so light
text on dark is as thin as in the browser. Numbers are written by `DSFormat`, which follows
`web/src/lib/format.ts`.

Shared views set their text with the iPhone's text styles (`Font.ui`), which on the Mac are the
dashboard's sizes. A page gives that text the dashboard's line box with `.dsPageLeading()`
(`lineHeight(.multiple(factor: 1.45))`, which macOS 26 applies to every text below that sets none),
so rows measure what the dashboard's do; `.ds(...)` text keeps its own.

## Components

`Mac/Design/` mirrors `web/src/components/ui`, each in every state (hover, pressed, focused,
disabled, selected, loading, error):

| Dashboard | Mac |
|---|---|
| Button (primary, secondary, outline, ghost, danger, destructive; xs, sm, md) | `.buttonStyle(.ds(...))`, `DSButton` |
| IconButton | `DSIconButton` |
| Input, Textarea, Select, Field | `DSTextField`, `DSTextArea`, `DSSelect`, `DSField` |
| Switch, CheckboxMark, Choice | `.toggleStyle(.ds)`, `DSCheckboxMark`, `DSCheckbox`, `DSChoice` |
| settings' Stepper | `DSStepper` |
| Tabs (segmented), the bar's and inspector's underlined tabs | `DSSegmented`, `DSUnderlineTabs` |
| Badge, StatusDot, StatusBadge, Kbd | `DSBadge`, `DSStatusDot`, `DSStatusBadge`, `DSKbd` |
| Tooltip, InfoTip | `.dsTooltip(_:)`, `DSInfoTip` |
| CopyButton, CopyInline, CopyField, CodeBlock | `DSCopyButton`, `DSCopyInline`, `DSCopyField`, `DSCodeBlock` |
| Menu, Popover | `.dsMenu(isPresented:entries:)`, `DSMenuButton`, `.dsPopover(isPresented:)` |
| Dialog, ConfirmDialog | `.dsDialog(isPresented:)` with `DSDialog`, `.dsConfirm(...)` |
| toasts (sonner) | `DSToasts`, from the window's root; shared views' `.toast` lands there too |
| EmptyState, ErrorState, ProblemNote, Skeleton | `DSEmptyState`, `DSErrorState`, `DSProblemNote`, `DSSkeleton` |
| PageHeader, Section, Group, SettingRow, SettingGroup, StatusLine, MoreRow | `DSPageHeader`, `DSSection`, `DSGroup`, `DSSettingRow`, `DSSettingGroup`, `DSStatusLine`, `DSMoreRow` |
| the settings' side list | `DSSideNavItem`, `DSSideNavHeading` |
| MarkField, MarkBackdrop | `MacMarkField`, `MacMarkBackdrop` |

Rules that hold everywhere:

- No box inside a box: a list is one container with hairlines between its rows.
- No icon tiles: icons stand bare (the dashboard's EmptyState and ProjectLogo are its only tiles).
- No explanatory paragraphs on screens: details go in tooltips (`DSInfoTip`), dialogs or the docs.
- No iPhone patterns: no Done bars, big pill tabs, 17-point text or full-width Save bars.

### How things are presented

- **Forms and flows** (create, edit, rename, New Environment): a sheet attached to the window,
  `.dsDialog(isPresented:)` with a `DSDialog` inside: the dashboard's header, body and footer, Cancel
  and the main action at the bottom right, Return for the main action and Escape to cancel.
- **Yes-or-no and destructive questions**: the Mac's alert, `.dsConfirm(...)`, with the dashboard's
  words and a destructive role where the dashboard's button is red.
- **Small choosers and details** (the project and environment pickers, Activity, the status):
  native popovers on the dashboard's surface, `.dsPopover(isPresented:)`.
- **Menus**: native menus (`Menu`, context menus); tooltips are the Mac's help tags.
- **The ⌘K palettes**: floating over the window near its top, as Spotlight and Open Quickly do,
  `.macPalette(isPresented:)`; Esc or a click outside closes them. The page behind is not dimmed.
- **Toasts**: the dashboard's, bottom right, from the window's root (`.macWindowRoot()`).
- **A field's suggestions** (the `$` variable references): a list floating under the field that
  leaves the keyboard in it, `DSOverlayKind.floating`; ↑/↓ move, Return or Tab inserts, Escape
  closes, as the dashboard's combobox does.
- **Keys that work anywhere on a page** (`/` to focus a search or filter): `.macKey(character:)`,
  matched by the character typed so it works whatever the keyboard needs for it (⇧7 on a Turkish
  keyboard), and never while a field or the terminal has the keyboard.

### A service's settings

Inside a service's Settings the shared pieces take the dashboard's settings look, from the
`kitInSettingsPage` environment value the page sets: `PaneSection` becomes a Setting (the title in
subtitle semibold, its line beside it), `CardList` becomes one card on surface-2 at 60%, and
`SmallButton` is outlined. Each section has its mark in a 40-point ring on the rail that runs down
to the next section.

## Layout

The main window is a `NavigationSplitView`. Its sidebar (`Mac/Shell/MacSidebar.swift`) has the
workspace first, in the rows' own inset; the places (Projects, Servers for administrators, Agents,
Settings); the favourite projects and the rest under All Projects, whose + lines up with the counts;
and the account at its foot. Rows are the dashboard's side-list items: 32 points, a 16-point icon
at 1.75 in one fixed frame, and the place in view raised as the dashboard's chosen segment is
(`--segment`, a one-point shadow, a half-point ring). Settings is a page of the main window; ⌘, and
the account menu open it.

The toolbar is the Mac's unified toolbar, its items in the dashboard's look with no glass behind
each (`sharedBackgroundVisibility(.hidden)`): on the home places Search with ⌘K, the installation's
status and New Project; in a project the project and environment pickers, the sections as the
dashboard's segmented control (⌘1–⌘4), Attention, Activity, Notifications, Find and Add. Home pages
lay their content on the dashboard's 1240-point column (`macPageColumn()`).

A toolbar item that holds more than one control is marked `.accessibilityElement(children: .contain)`:
without it every control in the item takes the item's name, so VoiceOver and the UI tests read all
four sections as "Architecture". The same goes for any container given an `accessibilityIdentifier`,
which otherwise replaces its children's identifiers. ⌘1–⌘4's titles in the View menu follow the
`macInProject` focused value, since the menus render again only when a focused value changes.

## Checking against the dashboard

Every screen is compared with the dashboard side by side, at the same window size, light and dark,
in each of its states, for its visual language: type, spacing, colour, states, content and
behaviour, not the dashboard's layout. A Debug build takes `-macStore <name>` (its own list of installations) and
`-macIgnoreMouse YES` (no hover from the real pointer) for this; `-openLink` with a dashboard address
of the paired installation opens any place. Known, accepted differences:

- Text is drawn by Core Text, not Chrome: glyph edges differ by a pixel, and on a display without
  Retina SwiftUI rounds each text's width to a whole point.
- Mac additions: the account menu's Settings, installations and Connect Another Installation; the
  entrance's Installation field, Paste Pairing Link and Try the Demo; This Mac in Settings.
