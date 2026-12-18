# The Mac app's design

The Mac app looks and behaves like the web dashboard (`web/` in servera-build/servera): the same
layout, sizes, spacing, colours, type, states and motion, drawn natively in SwiftUI. Mac strengths
stay: the menu bar and its shortcuts, windows, context menus, drag and hover. The iPhone app keeps
its own sizes (`Shared/Theme.swift`) and never uses what is described here.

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

## Components

`Mac/Design/` mirrors `web/src/components/ui`, each in every state (hover, pressed, focused,
disabled, selected, loading, error):

| Dashboard | Mac |
|---|---|
| Button (primary, secondary, outline, ghost, danger, destructive; xs, sm, md) | `.buttonStyle(.ds(...))`, `DSButton` |
| IconButton | `DSIconButton` |
| Input, Textarea, Select, Field | `DSTextField`, `DSTextArea`, `DSSelect`, `DSField` |
| Switch, CheckboxMark, Choice | `.toggleStyle(.ds)`, `DSCheckboxMark`, `DSCheckbox`, `DSChoice` |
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
- No sheets with Done bars: dialogs, menus and popovers are the dashboard's.

### Floating things

Dialogs, menus, popovers and tooltips float over the whole window as the dashboard's portals do.
A view asks for one with a preference (`DSPresent`); the host at the window's root
(`.macWindowRoot()`, which includes `.dsOverlayHost()`) draws it above everything, so nothing is
clipped by the view that asked, and the content keeps reading that view's state. A dialog dims the
page with `--overlay` and blurs it by 6 points; Escape and a click on the dim close it unless it is
busy. Menus answer ↑ ↓ ⏎ and Escape. Context menus (right-click) stay the Mac's own.

## Layout

The window has the dashboard's layout. Its title bar holds the top bar: the window's buttons sit
centred in its 56-point height (`MacWindowChrome`), and the bar's empty parts move the window and
zoom it on a double click. Home pages (Projects, Servers, Agents, Settings) have the bar and its tab
row over a 1240-point column (`macPageColumn()`); the column also keeps clear of the window's buttons,
so below about 1424 points of width it starts further right than the dashboard's. A project has the
dashboard's bar (logo, project and environment pickers, Attention, Activity, Notifications), its icon
rail and its framed panel. Settings is a page of the main window; ⌘, and the account menu open it.

## Checking against the dashboard

Every screen is compared with the dashboard side by side, at the same window size, light and dark,
in each of its states. A Debug build takes `-macStore <name>` (its own list of installations) and
`-macIgnoreMouse YES` (no hover from the real pointer) for this; `-openLink` with a dashboard address
of the paired installation opens any place. Known, accepted differences:

- The window's buttons and the column's clearance from them (above).
- Text is drawn by Core Text, not Chrome: glyph edges differ by a pixel, and on a display without
  Retina SwiftUI rounds each text's width to a whole point.
- Mac additions: the account menu's Settings, installations and Connect Another Installation; the
  entrance's Installation field, Paste Pairing Link and Try the Demo; This Mac in Settings.
