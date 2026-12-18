# Mac app: what the web dashboard has that the Mac app does not yet

The Mac app (`Mac/`, the `ServeraMac` target, [docs/mac.md](mac.md)) is built from the iPhone app's
code, so it does everything the iPhone app does. This page lists every screen, form, dialog and
action of the web dashboard (`web/src` in servera-build/servera) that the Mac app does not have yet,
screen by screen, so later sessions can close the gaps one at a time.

- **Missing**: the Mac has nothing equivalent.
- **Partial**: the Mac has some of it; the entry says what is missing.
- *Mac note*: fine on a phone, but a desktop needs more (hover, drag, keyboard, a wider layout).

Web paths are relative to `web/src/`; Swift paths to `Servera/Views/` unless they start with `Mac/`.
Nothing on this page is half built in the app: a feature is either complete or listed here.

## What the Mac has beyond the iPhone app

- Sign-in with the installation's address, email, password and two-step code, which pairs the Mac
  with a device token in the Keychain (`Mac/Views/MacWelcomeView.swift`). A pasted `servera://pair`
  link and `servera://` links opened from anywhere work as on the iPhone.
- A sidebar (workspace, projects with their state, Servers, Agents, the account), the project canvas
  with the dashboard's floating service panel, a project per window (context menu, or ⌘-click a
  card), and the dashboard's Settings in the Mac's Settings window (⌘,).
- The project command palette (⌘K, ⌘N), the Service and Go menus, keyboard shortcuts (section 18.2a),
  context menus on projects, hover on cards and sidebar rows.
- The terminal and the function editor inside the service panel.
- A menu bar item with each installation's state, failing and deploying projects.
- Local notifications when a deploy goes live, fails, or a service crashes, from the app's own
  polling (`Mac/Model/LiveNotifier.swift`), with a tap opening the service's deployments.

## Mac-only gaps (not on the web either, but expected of a Mac app)

- **Push notifications through APNs.** The Mac watches its installations every 20 seconds while it
  runs; nothing arrives while it is quit. Phone notifications (ADR 0077) need an APNs Mac
  registration and the relay's support for it.
- **Live updates.** The app polls (10–20 s) instead of following `GET /changes` (see section 1).
- **Widgets.** The iPhone's Status widget has no Mac build.
- **Phone notifications pane.** Hidden on the Mac (it is the phone's); the Mac's own pane is
  Settings → This Mac.
- **Drag and drop.** A canvas card moves with press-and-hold then drag (the iPhone's gesture);
  a plain drag, Compose files dropped on the canvas or the New Project sheet, and logo files dropped
  on the logo fields are missing.
- **Canvas navigation.** Pinch and the Fit button work; scroll-wheel panning and ⌘+/⌘− zoom on the
  canvas are missing.
- **Charts and histograms on hover.** Reading a chart value needs press-and-hold, as on the phone.
- **Logs detail beside the list** rather than in a sheet; the service Settings table of contents.
- **Settings pane deep links** (`?section=`) and dashboard `https://` links handed to the app.
- **Mac App Store build.** The app is distributed as a Developer ID disk image for now.

## 0. Endpoint-level gaps (no caller anywhere in the Swift code)

| Area | Web endpoints never called by the iPhone app | Web caller |
|---|---|---|
| Sign-in | `GET /auth/providers` (the Mac now calls `POST /auth/login`, `/auth/login/two-step` and `/auth/logout` to pair itself) | `features/auth/LoginPage.tsx`, `SignInButtons.tsx`, `app/AppShell.tsx` (Sign Out) |
| Account security | `GET /me/security`, `PATCH /me` (rename), `POST /me/password`, `POST /me/two-step/{setup,enable,disable,recovery-codes}`, `DELETE /me/sessions/:id` | `features/settings/AccountSection.tsx` |
| Device pairing | `POST /account/devices/pairing` is called by the Mac's sign-in only; there is still no Connect a Phone screen | `features/settings/DevicesCard.tsx` |
| Sign-in providers | `PUT /settings/sign-in/policy`, `POST/PATCH/DELETE /settings/sign-in/providers[/:id]`, `POST/DELETE /settings/sign-in/providers/:id/scim-token` | `features/settings/SignInSection.tsx` |
| Invites | `GET /invites/:token`, `POST /invites/:token/accept` | `features/auth/InvitePage.tsx` |
| First-run setup | `POST /setup` (the iPhone only reads `GET /setup`/checklist) | `features/auth/SetupPage.tsx` |
| Canvas | `POST /projects/:id/arrange` | `features/project/ProjectCanvas.tsx` `ArrangeButton` |
| Cron | `GET /services/:id/cron-runs` | `features/service/CronRuns.tsx` |
| Buckets | `GET /services/:id/bucket`, `POST /services/:id/bucket/credentials`, `POST /services/:id/bucket/mirror`, `POST /services/:id/bucket/restore` | `features/service/BucketTab.tsx` |
| Service HTTP log | `GET /services/:id/http-logs` | `features/service/LogsTab.tsx` (HTTP view) |
| Backups (installation) | `GET /settings/recovery-key`, `POST /settings/recovery-key/saved`, `POST /settings/backup-target/host-key`; `PUT`/`DELETE /settings/backup-target` are reachable only read-only | `features/settings/backups/Destination.tsx`, `RecoveryKit.tsx` |
| GitHub App | `POST /github/manifest` (create the GitHub App) | `features/settings/GitHubSection.tsx` |
| Git tree | `GET /git/tree` (folder and watch-pattern suggestions) | `features/service/settings/pathSuggestions.ts`, `SettingsTab.tsx` |
| Upgrades | `POST /system/upgrade` and `POST /system/upgrade/nodes` are dashboard-only on the iPhone: it needs a password re-check it cannot do | `features/settings/UpdatesSection.tsx`, `UpgradeFlow.tsx` |
| Live updates | `GET /changes` (SSE stream of what changed). The iPhone polls every 10–15 s instead | `lib/liveChanges.ts` (`useLiveChanges` in `AppShell`) |

---

## 1. App shell and cross-cutting behaviour

- **Missing: live change stream.**
  - Web: `lib/liveChanges.ts` keeps an `EventSource` on `/changes` open. A change made by an agent, the CLI, a teammate or a finishing deploy refreshes the affected queries at once.
  - iPhone: polls instead (`ProjectView` every 10 s; projects, project, bar and settings every 15 s).
  - *Mac note:* a desktop window stays open for hours, so it should use the stream.
- **Missing: account menu items** (web `app/AppShell.tsx` `AccountMenu`):
  - **Appearance**: Light / Dark / Automatic (`lib/theme.ts`). The iPhone always follows the system and has no override.
  - **Keyboard Shortcuts** (opens `ShortcutsDialog`).
  - **Sign Out** (`POST /auth/logout`). The iPhone offers Unpair, a different concept.
- **Missing: the "joined workspaces" note** (`lib/joinedNote.ts`). After a provider sign-in that joined workspaces, the web tells the user once. There is no counterpart, because the app has no provider sign-in.
- **Missing: web URL handling.**
  - The web's deep links are https routes: `/projects/:id?env&service&tab&deployment&section&volume`, `/projects/:id/logs?env&log=`, `/projects/:id/settings?section=`, `/invite/:token`, `/cli-login?code=`.
  - The iPhone's `onOpenURL` (`App/ServeraApp.swift`) understands only `servera://pair` and `servera://open`, and `Destination` (`Model/Destination.swift`) carries no settings `section`, no `volume`, and no log line.
  - *Mac note:* a desktop user pastes or clicks dashboard links all the time, so those need handling.
- **Partial: update dot on the Settings place.** The web HomeBar puts a dot on "Settings" when a newer release exists (`app/HomeBar.tsx`). The iPhone tab bar has no badge; it shows the Update notice on Projects instead (`Home/HomeNotices.swift`).
- **Partial: keyboard shortcuts.** See section 18 for what the Mac has and what is still missing.

## 2. Home / projects list

Web: `features/projects/ProjectsPage.tsx`, `app/HomeBar.tsx`. iPhone: `InstallationView.swift`, `Home/HomeBar.swift`, `ProjectCard.swift`.

- **Missing: global search palette, ⌘K outside a project** (`app/HomeBar.tsx` `GlobalSearch`). The Mac's ⌘K works inside a project only; the web's global palette offers:
  - **Projects**: every project, with its logo and service count.
  - **Services**: every service of every project, opening the project with that service selected.
  - **Go to**: Projects, Servers (admin), Agents, Settings.
  - **Create**: New Project…, Import from Railway….
  - A "Search ⌘K" button in the bar opens it.
- **Missing: sort menu.** Recent Activity / Name / Date Created, remembered in `localStorage` (`servera.projects.sort`). The iPhone always sorts by last activity.
- **Missing: grid / list view switch.** The list view is a table with Project · Services · Status · Activity columns, remembered as `servera.projects.view`. The iPhone has the grid only.
- **Partial: "N failing" filter.**
  - Web: a toggle button that shows only failing projects.
  - iPhone: the same "N failing" text, but it cannot be tapped.
- **Partial: project filter.**
  - Web: matches service names inside each project too, and is always shown.
  - iPhone: matches name and description only, and appears only above 4 projects.
  - Web: `/` focuses the filter, Esc clears it and leaves it.
- **Missing: open a service straight from a card.**
  - Web: each service tile on a card is a link to that service (`ServiceTile`), with a hover tooltip "name · state".
  - iPhone: the whole card is one button that opens the project.
- **Missing: `#import` / `#new` hash entry points.** The web's last welcome step opens these dialogs. The iPhone reaches them only through New Project.

## 3. New project flows

Web: `features/new/NewProjectPage.tsx`, `features/compose/*`, `features/projects/ImportRailwayDialog.tsx`. iPhone: `Home/HomeNewProject.swift`, `HomeComposeImport.swift`, `HomeRailwayImport.swift`.

The palette (repository, database with earlier majors, template catalog with categories, image with examples, bucket, Compose, Railway, empty project, "let your AI agent build it") is at parity. Gaps:

- **Missing: Compose import into an existing project.**
  - Web: `/import/compose?project=<id>` imports into that project. It is reached from the project palette and from a file dropped on the canvas.
  - iPhone: `HomeComposeImport` always creates a new project. In the project's + menu (`Project/Add/ProjAddMenu.swift`), "From a Docker Compose File" is wired to an empty action (`Button {}`).
- **Missing: drag and drop of the Compose file.**
  - Web: a drop zone on the File tab (`ComposeImportPage.tsx` `onDrop`).
  - iPhone: uses `fileImporter` only.
  - *Mac note:* drag and drop is expected on a Mac.
- **Partial: Compose editor.**
  - Web: the YAML is syntax-highlighted (`compose/yamlHighlight.tsx`) and Tab inserts two spaces.
  - iPhone: a plain text editor.
- **Partial: Compose preview.**
  - Web: the services are drawn as a canvas preview (`ComposePreviewCanvas.tsx`) and clicking one opens its inspector (`ComposeInspector.tsx`).
  - iPhone: shows a list and a sheet. *Mac note:* desktop layout only; the same data is shown.
- **Keyboard (palette):**
  - Web: arrow keys move through the rows, Enter picks, Esc or Backspace on an empty field goes back a level (`PaletteInput`), and Enter deploys a typed image.
  - iPhone: none.

## 4. Project canvas

Web: `features/project/ProjectPage.tsx`, `ProjectCanvas.tsx`, `ConnectionEdge.tsx`, `canvasLayout.ts`. iPhone: `ProjectView.swift`, `ProjectCanvas.swift`.

- **Missing: Arrange by connections.**
  - Web: a canvas control (`ArrangeButton`, shown with 2+ services) calls `POST /projects/:id/arrange`, glides the cards to their new places, refits, and shows an "Arranged by connections" toast with **Undo**. Undo patches each service's previous `canvasX`/`canvasY`.
  - iPhone: none.
- **Partial: canvas controls.**
  - Web: React Flow `Controls` has zoom in, zoom out and fit view.
  - iPhone: has a single "Fit the canvas" button. Zoom is by pinch or double-tap only.
  - *Mac note:* the Mac also needs scroll-wheel and trackpad panning, and ⌘+/⌘− zoom.
- **Partial: moving a card.**
  - Web: drag a card at once; the move is saved on drop.
  - iPhone: a 0.2 s touch-and-hold lifts the card first.
  - *Mac note:* a plain mouse drag should move a card.
- **Missing: hover highlighting.** Hovering a card on the web highlights its connections (`onNodeMouseEnter` → `hoveredId`). Touch has no hover. *Mac note.*
- **Missing: drop a Compose file on the canvas.**
  - Web: dropping a `.yml`/`.yaml` file shows a "Drop a Compose file" overlay, then opens the import preview for this project.
  - Web: dropping any other file shows a toast: "Drop a Compose file (.yml or .yaml) to import its services".
  - iPhone: none.
- **Partial: empty project.** The Mac shows "This project is empty" with **Add to Project** (the palette's Add group); the pending-changes bar stays hidden while the canvas is empty, as on the iPhone.
- **Partial: floating toolbar.**
  - Web: **Find ⌘K** and **Add** buttons over the canvas, both opening the command palette.
  - Mac: the "+" menu and a ⌘ palette button in the window toolbar; no buttons over the canvas itself.
- **Partial: migration panel placement.**
  - Web: the Railway move panel sits on the canvas, under the pending-changes bar, and can be folded (`MigrationPanel.tsx`, "Fold").
  - iPhone: a bar button opens it in a sheet, and only while the current environment is moving.
- **Keyboard:** Esc closes the inspector and ⌘K opens the palette on the Mac; ⇧↵ (deploy the pending changes) is missing (section 18).

## 5. Project bar and its panels

Web: `app/ProjectLayout.tsx`, `app/ProjectPickers.tsx`, `features/project/ActivityFeed.tsx`, `PendingChangesBar.tsx`, `ReviewChangesDialog.tsx`, `MigrationPanel.tsx`, `CutoverDialog.tsx`. iPhone: `Project/ProjectScreen.swift`, `Project/ProjectActions.swift`, `Project/Bar/*`, `Changes/PendingChangesBar.swift`, `ServiceConfig/SvcReviewChanges.swift`.

Present on the iPhone: the attention popover, activity feed, notifications note with the webhooks link, pending-changes bar with Review / Deploy / Discard all, review dialog (per-service include, note, Put back), and the migration panel with cutover, copy, move back and finish.

- **Missing: project switcher.**
  - Web: the project name in the bar is a searchable picker (`ProjectPicker`: "Find a project…", every project with its logo and a check on the current one, and **New Project** at the bottom).
  - iPhone: the name is plain text. To change project you go back to the list.
- **Partial: environment picker.** The menu has the same items (environments, Pull Requests, Sync From…, New Environment, PR link), but no "Find an environment…" search field. This matters with many preview environments.
- **Partial: Logo in the bar.** The web's left logo links to all projects. The iPhone has a "Projects" back button. *Mac note:* this is equivalent.
- **Keyboard:** ⇧↵ (`aria-keyshortcuts="Shift+Enter"` on Deploy in `PendingChangesBar.tsx`) deploys everything waiting, from anywhere on the canvas. Missing on the iPhone.

## 6. Environments

Web: `features/project/EnvironmentSwitcher.tsx` (`NewEnvironmentDialog`), `SyncEnvironmentDialog.tsx`, `features/project/settings/EnvironmentsSection.tsx`. iPhone: `Project/Environments/ProjEnvironmentSheets.swift`, `Project/Settings/ProjEnvironmentsSection.swift`.

- New Environment (name, copy from), Sync From… (per-setting and per-variable choices, shared variables) and Rename / Delete in settings are all present.
- **Partial:** the picker has no search field (see section 5).
- No other gaps.

## 7. Project settings

Web: `features/project/settings/*` (General, Shared Variables, Environments, Previews, Tokens, Webhooks + `WebhookSheet`, Danger Zone). iPhone: `Project/ProjectSettingsScreen.swift`, `Project/Settings/*`.

- All seven sections are present with their controls:
  - logo, name, description, project ID copy, GitHub build logs, move to workspace;
  - the shared-variables editor with seal and `.env`;
  - environment rename and delete;
  - previews (toggle, copy from, at most, sleep after, approve / run, check now, turn off);
  - project tokens (access, expiry, shown once, revoke);
  - webhooks (presets, events, environments, headers, pause/resume, test, deliveries, edit, delete);
  - danger zone (delete services, delete project, delete without backup).
- **Partial: section deep link.**
  - Web: `/projects/:id/settings?section=webhooks`. The bell's "Set up webhooks" uses it.
  - iPhone: opens the webhooks section in a sheet from the bell. There is no URL form.
- **Partial: layout.** *Mac note:* the web shows a left table of contents on wide screens (`SettingsPage.tsx` `NAV`), while the iPhone uses a list that pushes each section.

## 8. Observability

Web: `features/observability/*`. iPhone: `Project/ObservabilityScreen.swift`, `Project/Observability/*`.

- At parity: range menu, Live/Paused, Add Block (with a live preview), Edit…, Full/Half Width, Move Up/Down, Remove, "Start with a Simple Dashboard", and logs/HTTP block filters.
- **Partial: chart reading.** *Mac note:*
  - Web: a crosshair tooltip on mouse hover (`TimeChart.tsx` `onMouseMove`).
  - iPhone: needs a touch-and-hold followed by a drag (`ProjTimeChart.swift` `LongPressGesture` → `DragGesture`).
  - A Mac needs hover (`onContinuousHover`).
- **Missing: drag to reorder blocks.** Neither app has it; both use Move Up/Down. Not a gap, noted for completeness.

## 9. Logs (project)

Web: `features/logs/*`. iPhone: `Project/ProjectLogsScreen.swift`, `Project/Logs/*`.

Present on the iPhone:
- search with tag, field and operator suggestions;
- histogram (tap a step to narrow);
- quick and custom ranges;
- live tail;
- export (Download as / Copy as: text, JSON, CSV);
- Load older, and jump to the oldest and newest line;
- the line detail (attributes, raw, Previous/Next, View in Context, Copy as JSON, Copy Permalink, copy message).

Gaps:

- **Partial: detail layout.**
  - Web: the detail opens beside the list (list 42%, detail 58%), with a **Full width** toggle (`LogDetail.tsx` `onExpand`) and Close.
  - iPhone: opens the detail in a sheet. *Mac note:* this should be a split view or inspector.
- **Keyboard:**
  - `/` focuses the search (`SearchBox.tsx`).
  - In the suggestions, ↑/↓ move, Tab or Enter completes a tag, and Esc closes the list.
  - None of this exists on the iPhone.
- **Partial: histogram reading.** The web shows a step's counts on hover. The iPhone needs a finger held on the step. *Mac note.*

## 10. Service panel tabs, one by one

Web: `features/service/*`. iPhone: `Service/*`.

The tab set and order are identical:
- **App:** Overview, Code (functions only), Deployments, Logs, Terminal, Variables, Settings.
- **Database:** Overview, Database, Backups (not on a standby), Logs, Terminal (project admins only), Variables, Settings.
- **Bucket:** Overview, Settings.

### 10.1 Panel shell (`ServicePanel.tsx` vs `Service/ServicePanel.swift`)

- **Partial: keyboard.**
  - Web: bare `1`–`N` switch tabs; the Mac uses ⌥⌘1… from the Service menu (bare digits would reach the menu before a text field). Tab pills do not show their number.
  - Esc closes the panel on the Mac too ("Close (Esc)").
- **Bug / partial: Terminal tab shown to non-admins on databases.** The iPhone always calls `PanelTab.tabs(for:)` with the default `projectAdmin: true`. The server then refuses the session.
- **Missing: "changed" dot** on the Variables and Settings tab labels when they hold undeployed changes.
- **Partial: deploying from the service's changes bar.**
  - Web: "Deploying <name>" toast, then a jump to Deployments.
  - iPhone: only hides the bar.
  - iPhone also hides the bar when the service has no deployment yet; the web shows it whenever anything is pending.
- **Missing: settings-section deep link.** `PanelRequest` carries `tab` and `deploymentID`, but no `section`.

### 10.2 Overview (`OverviewTab.tsx`, `Attention.tsx`, `openAttention.ts`, `CronRuns.tsx`)

- **Missing: Needs Attention list.** It shows the service's own attention items, each with a fix button (Variables, Domains, Source, Settings) that opens the right tab and section. The iPhone shows attention project-wide only (`ProjAttentionList`).
- **Missing: the fix button on a failed status card.**
  - "Memory Limit" when the service was killed for running out of memory; it opens Settings → Scale.
  - "Build Settings" when the error names the Dockerfile or the build or start command; it opens Settings → Build.
  - The iPhone shows only Redeploy and View Logs.
- **Missing: "Public: None" row with Generate Domain.** It appears for an app with no domain and no TCP proxy.
- **Missing: TCP proxy rows** (`domain:port → :appPort` with copy).
- **Partial: cron schedule.**
  - Web: in words ("every 5 minutes (UTC)", `describeSchedule`).
  - iPhone: shows the raw cron string. A `describeSchedule` exists, but it is private to `BackupsTab.swift`.
- **Missing: Cron Runs section.** See 10.9.
- **Missing: Replicas section.**
  - Web: each replica with its state, "Out of memory", its server, CPU, memory, and restarts or uptime.
  - iPhone: shows "· N replicas · restarted N times" only.
- **Partial: serverless function heading.**
  - Web: "N running" / idle (`activitySummary`).
  - iPhone: always "Online".
- **Partial: Activity charts:**
  - no "No activity in this range" empty state;
  - no "of N vCPU" or "of X MB" limit notes;
  - no dashed limit lines;
  - no info tips for Requests (5xx share) and Response time (p95).
- **Bucket Overview:** see 10.10.

### 10.3 Deployments (`DeploymentsTab.tsx`, `LogViewer.tsx` vs `DeploymentsTab.swift`, `DeploymentSheet.swift`)

- **Missing: Deploy Now** in the "No deployments yet" empty state.
- **Missing: progress steps** under an in-progress row: Queued › Building › Deploying, or "Waiting for CI" › …
- **Partial: row details.**
  - No "started in X" on the live row.
  - "Waiting" instead of "Waiting for CI".
  - The menu says "Deploy Latest" instead of "Deploy Latest Commit" / "Deploy Latest Image".
  - No hints under Redeploy ("Its code, with today's settings") or Roll Back to This ("Its code and settings, as they were").
- **Partial: commit link and avatar are GitHub-only** (`DeploymentSheet.commitURL`). The web uses `commitUrl` and a provider mark, so GitLab, Gitea and Forgejo work too.
- **Partial: the deployment sheet's build and deploy logs.** The iPhone uses a plain `LogLines` view. It lacks:
  - the filter field and match highlighting;
  - **Download** (`<service>-<sha>-build.txt` / `-deploy.txt`);
  - jump to the first and newest line, and follow mode;
  - the level bar;
  - a date column when the lines span several days;
  - the stream state: Connecting…, Reconnecting…, "unavailable".
- **Keyboard:** Esc closes the deployment sheet; `/` focuses the log filter. Both missing.

### 10.4 Logs tab (`LogsTab.tsx`, `LogViewer.tsx` vs `LogsTab.swift`)

- **Missing: HTTP view.**
  - Web: an Output | HTTP switch, for apps with a domain. HTTP lists the last 200 requests (time, method, path, status, duration, user agent), with a filter, refreshing every 5 s.
  - Endpoint: `GET /services/:id/http-logs`, never called by the iPhone.
- **Missing: Pause / Resume**, with "Paused · new lines wait until you resume".
- **Missing: Download** of the shown lines (`<service>-logs.txt`).
- **Missing: "Open in the project's Logs"** (pre-filtered with `@service:<name>`).
- **Missing: follow mode and the jump buttons.** The iPhone always scrolls to the bottom, even while the user reads older lines.
- **Missing: filter match highlighting**, `/` to focus the filter, and Esc to clear it.
- **Partial: per-line details.**
  - The warn level is not coloured.
  - No `#n` replica prefix.
  - No date column across days.
- **Missing: error state with Retry.** The iPhone reconnects silently.

### 10.5 Variables (`VariablesTab.tsx`, `variables/VariablesEditor.tsx`, `ReferenceInput.tsx` vs `VariablesTab.swift`, `ServiceConfig/SvcVariable*.swift`, `SvcReferenceField.swift`)

- Near parity.
- **Partial: reference chip tooltip.** On hover, the web shows the masked resolved value. The iPhone does not. *Mac note.*
- **Keyboard, reference field:** ↑/↓ move through the `$` completions, Enter or Tab inserts, Esc closes. Esc also cancels an inline edit (`VariablesEditor.tsx`). Missing on the iPhone (touch-only).
- **Partial: paste of a multi-line `.env`.** On the web, pasting into the add row creates the variables at once (`onPasteEnv`). The iPhone has a separate `.env` paste flow. Verify that the Mac paste behaviour matches.

### 10.6 Terminal (`TerminalTab.tsx`, `TerminalView.tsx` vs `TerminalTab.swift`, `Service/Code/Term*.swift`)

- Near parity: database client and shell, replica picker, Restart and Reconnect. On the Mac the terminal runs inside the panel, as on the web, with Expand for a larger one; ⌘+/⌘−/⌘0 and a pinch change the type size.
- See the admin gating bug in 10.1.
- Not verified by hand yet: selection, ⌘C and ⌘V in SwiftTerm's Mac view (they are SwiftTerm's own).

### 10.7 Code, for functions (`functions/CodeTab.tsx`, `CodeEditor.tsx`, `TestPanel.tsx`, `FunctionActivity.tsx` vs `Service/CodeTab.swift`, `Service/Code/Fn*.swift`)

- Near parity: files, add and remove, Test, ⌘S Deploy, read-only repository mode, variable completion, requests. On the Mac the editor is in the panel, with the system's find bar (⌘F), undo and Tab for the file's indent.
- **Partial: editor features (CodeMirror):**
  - auto-closing brackets and quotes;
  - active-line, matching-bracket and selection-match highlights;
  - HTML and XML/SVG syntax colouring (`FnSyntax` has neither).

### 10.8 Backups (`BackupsTab.tsx`, `PitrCard.tsx`, `PointInTimePicker.tsx`, `DrillsCard.tsx` vs `Service/BackupsTab.swift`, `Service/Database/DBPitrCard.swift`)

- Near parity.
- **Partial: point-in-time restore precision.**
  - Web: picks down to the second, with hour, minute and second lists, and greys out times outside the recovery window.
  - iPhone: a compact `DatePicker` with minutes only.

### 10.9 Cron runs (`CronRuns.tsx`): missing entirely

- **Runs** heading with "Next in …".
- The run list:
  - status dot: succeeded, failed, running or skipped;
  - "Scheduled" or "Run by <name>";
  - exit 0, the failure detail, or "skipped: the previous run was still running";
  - duration and start time.
- Tapping a run folds out the end of its output.
- **Show older** (10, then 20 more at a time).
- Polling: every 3 s while a run is going, otherwise every 30 s, plus a refresh just after Run Now.
- Endpoint: `GET /services/:id/cron-runs`.

### 10.10 Bucket "tab", the bucket's Overview (`BucketTab.tsx`): missing entirely

- **Bug:** on the iPhone, a bucket opens the generic app Overview, with:
  - a status hero and Deploy Now / Redeploy;
  - a meaningless private internal-hostname row.
- **Missing pieces:**
  - "This bucket is not created in <env> yet" with **Create Bucket**.
  - **Objects** and **Size** stats.
  - **Connection**, each row with copy: Bucket, Endpoint, Region, "URL style: path", Access key ID, and Secret access key (Show/Hide, copy). Also "Created … in <env>".
  - **Use it from a service**: a code block with a References / `.env` values switch, the secret masked, and Copy.
  - **Off-site copy:**
    - last copy time and object count, the mirror error, the restore state;
    - **Copy Now** (`POST /bucket/mirror`);
    - **Restore from copy** (`POST /bucket/restore`), with confirmation and polling.
  - **Reset credentials** (`POST /bucket/credentials`), with confirmation. It reports which services were redeployed.

## 11. Service settings, section by section

Web: `features/service/SettingsTab.tsx`, `features/service/settings/*`, `DomainRow.tsx`, `CloudflareDomain.tsx`, `RateLimitDialog.tsx`, `MonitorsSection.tsx`, `features/database/*Setting*.tsx`, `HighAvailability.tsx`, `DatabaseSection.tsx`. iPhone: `Service/ServiceSettingsTab.swift`, `ServiceConfig/*`, `Service/Database/DatabaseSettingsSection.swift`, `DBVersionSettings.swift`, `DBHighAvailability.swift`, `DBExtensions.swift`.

The structure, section list, shared draft with its Unsaved changes bar, filter box, jump chips and "No settings match" state are all present.

- **Page shell:**
  - **Missing: `?section=` deep link.** An attention item about a domain or a source opens Settings at the top instead of at Networking or Source (`Project/Bar/ProjBarPanels.swift` `ProjAttentionList.open` passes only `tab`).
  - **Partial: filter granularity in Database.**
    - iPhone: the whole Database section is one filter block. "password" shows every database setting.
    - Web keywords that the iPhone never matches: pgbouncer, pool, rebuild, collation, locale, valkey, modules, upgrade, major, lts, replica, failover, ha, pgvector, postgis, timescaledb, pg_cron, pgcrypto, uuid, trigram, username, login, rotate, reset, and more.
  - **Missing: `/` to focus the filter and Esc to clear it.**
  - **Missing: wide-layout table of contents.** At 800 px and wider, the web shows a sticky section list beside the content. *Mac note.*
  - **Cosmetic:** in Database, Image and Update automatically come after Extensions on the iPhone, but before Pooling on the web.
- **General:** no gaps.
- **Source:**
  - **Missing: Root directory folder suggestions** (`GET /git/tree`).
    - Web: a "Folders in the repository" popover, picked with ↑/↓ and Enter, and a note when the tree was truncated.
    - iPhone: a plain field.
  - **Missing: Watch paths pattern suggestions** ("Patterns from the repository"), from the same tree.
  - **Partial: Watch paths description.** With a root directory set, the web explains that pushes changing `/<root>` deploy when no pattern is set. The iPhone text never changes.
  - **Partial: branch picker.** No "Find a branch" search; the iPhone uses a plain menu.
  - **Partial: repository picker:**
    - no "Git servers" link and no Refresh button;
    - "Connect GitHub, GitLab, Gitea or Forgejo" is not a link;
    - search ignores the connection name;
    - no private-repository lock on the collapsed field.
  - **Partial: image registry line.** "· Registries" does not link to workspace Settings → Registries.
- **Build:** no gaps.
- **Deploy:** no gaps.
- **Networking:**
  - **Partial:** "Connect Cloudflare in Settings…" is not a link.
  - **Partial:** saving a rate limit shows no "<host>: N/min per visitor" toast.
- **Scale:** **Partial:** the server list loads once. The web polls it every 10–30 s, so online state and the Move to… candidates stay current.
- **Storage (volume):** no gaps.
- **Database settings** (credentials, password rotation, Postgres, Redis and MySQL version and rebuild, HA and standby, image and auto-update, pooling, extensions): no gaps apart from the filter.
- **Backups schedule:** no gaps.
- **Alerts (monitors):** no gaps.
- **Danger Zone:** no gaps.

## 12. Database tools (Database tab)

Web: `features/database/DatabaseTab.tsx`, `PgData.tsx`, `DataGrid.tsx`, `MongoData.tsx`, `RedisData.tsx`, `QueryView.tsx`, `HealthView.tsx`, `JsonTree.tsx`. iPhone: `Service/DatabaseTab.swift`, `Service/Database/*`.

Present on the iPhone:
- SQL data: tables, paging, sort, a filter builder, a row sheet, and staged changes with Apply/Discard.
- Mongo: documents, filter, sort, edit, new, delete.
- Redis: keys, TTL, edit, delete.
- Query: history, allow writes, back up first, ⌘↵.
- Health: findings with their actions.

Gaps:

- **Partial: Health actions that need a deploy.** On the web they mark the panel pending at once (`onPendingDeploy`). On the iPhone the changes bar appears only on the next refresh, up to 15 s later.
- **Missing: Mongo document editor keys.** ⌘↵ saves and Esc cancels (`MongoData.tsx`).
- *Mac note:* the web `DataGrid` is a spreadsheet-like grid. On a Mac, a `Table` with column resizing and keyboard row navigation would match it better than the phone's row sheets.

## 13. Volumes, buckets, functions

- **Volume panel** (`features/volume/VolumePanel.tsx`, `VolumeBackups.tsx` vs `ServiceConfig/SvcStorage.swift` `SvcVolumeSheet`):
  - Metrics, backups and settings are at parity.
  - **Missing: open the owning service.** On the web, both the header's service name and the "in <service>" link open it. On the iPhone the subtitle is plain text.
  - **Keyboard:** Esc closes the panel. Missing.
- **Buckets:** see 10.10. The whole Overview is missing, and creating a bucket from the project's + menu works.
- **Functions:**
  - Creating one (`functions/NewFunctionForm.tsx` vs `ProjFunctionForm`) is at parity.
  - Code editor gaps: see 10.7.

## 14. Workspace / account settings panes

Web: `features/settings/*`. iPhone: `Settings/*`.

The pane list and order match. The iPhone adds two panes of its own: Phone notifications (iOS-specific) and CLI Sign-in (a separate `/cli-login` page on the web).

Many iPhone controls are "dashboard-only": they open an alert with Open Dashboard (`Settings/SetKit.swift` `.dashboardOnly`). On the Mac each of these is a gap.

- **Profile & security** (`AccountSection.tsx`, `DevicesCard.tsx` vs `SetAccountPane.swift`):
  - **Name:** dashboard-only. The web edits it inline (`PATCH /me`).
  - **Partial: two-step status.** Missing "On since …" and "N of 10 recovery codes left", in warning colour at 3 or fewer.
  - **Missing: two-step setup.** The QR code, "Cannot scan? Enter the key instead" (with copy), the six-digit code field, and Turn On.
  - **Missing: the recovery codes shown once**, with Copy, **Download** (.txt) and "I Saved Them".
  - **Missing: Turn Off and New Recovery Codes.** Both need the password plus a code.
  - **Missing: Change Password** (current, new, again; at least 12 characters).
  - **Missing: identity-provider rows** ("Connected", or **Connect**), and the `sso_error` toast.
  - **Missing: Sessions.**
    - The list: device, IP address, signed-in time, "This browser" / "Active …"; the first five, then Show more.
    - Per-row **Sign Out**, and **Sign Out Everywhere Else** with confirmation.
  - **Missing: Connect a Phone.**
    - A QR code valid for 2 minutes, with a countdown and New Code. It polls every 2 s and closes when the phone arrives (`POST /account/devices/pairing`).
    - *Mac note:* this is how a Mac app would pair a phone.
  - **Partial: phone rows** lack the "notifications on" tag.
- **Workspace (General):** no gaps. **Nit:** the workspace switcher menu lacks each workspace's logo.
- **Members:** no gaps. **Nit:** no exact invite expiry on hover.
- **Project access** (in Create Token):
  - **Partial:** the row of removable selected-project chips is missing.
  - The same gap applies to API Tokens.
- **Git providers** (`GitHubSection.tsx` vs `SetGitPane.swift`):
  - **Missing: Create GitHub App.** Organization field, "Other accounts can install it", and the manifest form POST to GitHub (`POST /github/manifest`).
    - *Mac note:* this needs a browser hand-off.
  - **Missing:** the `?github=installed|error|invalid-state` return toast.
- **Git servers:** no gaps.
- **Registries:** no gaps.
- **Cloudflare:** no gaps.
- **Notifications:** no gaps. **Nits:** absolute-time tooltips.
- **Backups** (`backups/BackupsPane.tsx`, `Destination.tsx`, `RecoveryKit.tsx` vs `SetBackupsPane.swift`). Read-only on the iPhone; missing:
  - **Destination Test**: write, read back, delete, then "Works".
  - **Remove**, with confirmation.
  - **Add / Change Destination dialog:**
    - Provider picker with 7 entries: Hetzner Storage Box, Backblaze B2, Cloudflare R2, Amazon S3, Wasabi, Other SFTP, Other S3-compatible.
    - SFTP fields: host, port, user, password or private key.
    - S3 fields: region, account ID, endpoint, bucket, keys.
    - More options: prefix, path-style addressing, skip host check, plain HTTP.
    - **SFTP host-key trust step** (`POST /settings/backup-target/host-key`): the fingerprint, then Trust and Save.
    - **Test and Save.**
  - **Recovery kit:**
    - **Download Kit / Download Again** (`GET /settings/recovery-key`, saved as a .txt file).
    - **I've Saved It** (`POST /settings/recovery-key/saved`).
    - *Mac note:* this becomes a file save panel.
- **Sign-in** (`SignInSection.tsx` vs `SetSignInPane.swift`). Read-only on the iPhone; missing:
  - **Add / Edit Provider dialog:**
    - The provider list: Google, Microsoft Entra ID, Okta, Keycloak, other OIDC, SAML 2.0, GitHub.
    - Per-provider setup steps and fields: tenant, domain, realm, issuer, SAML metadata URL or XML, client ID and secret, button name with a live preview, e-mail domains.
    - "Without an invitation, join" (workspace and role).
    - "Trust its e-mail addresses".
  - **Groups editor:** group → workspace → role rows, the groups claim, and "Only people in these groups".
  - **SCIM:** Turn On / New Token, shown once with the base URL; Turn Off.
  - **Remove provider**, with confirmation.
  - **The "Only through identity providers" switch** (`PUT /settings/sign-in/policy`).
- **API tokens:** near parity. Missing the selected-project chips (see above).
- **Audit log:** no gaps. **Nit:** no absolute-time tooltip.
- **Updates** (`UpdatesSection.tsx`, `UpgradeFlow.tsx` vs `SetUpdatesPane.swift`):
  - **Missing: Upgrade / Try Again and Upgrade N Servers.** Both are dashboard-only, because the web asks for the password (and a two-step or recovery code) first.
  - **Partial: the celebration.** No confetti, and no **What's New** button that scrolls to the notes.

## 15. Servers / nodes

Web: `features/nodes/*`. iPhone: `Servers/*`.

- **Servers list:** no gaps.
- **Server detail:** no gaps. **Nits:** the restart count and the joined date are tooltips on the web.
- **Add server:** no gaps.

## 16. Agents

Web: `features/agents/AgentsPage.tsx`. iPhone: `Agents/AgentsScreen.swift`.

- No functional gaps.
- **Partial:** the web syntax-highlights the prompt and the snippets (prose, shell, JSON, markdown). The iPhone shows plain monospaced text.

## 17. Auth, sign-in and welcome

Web: `features/auth/*`, `features/welcome/*`. iPhone: `WelcomeView.swift`, `ConnectSheet.swift`, `Model/PairingLink.swift`, `Home/HomeWelcome.swift`, `Home/HomeNotices.swift`.

The iPhone never signs in with credentials. It pairs through a `servera://pair` link taken from the dashboard's QR code.

- **Partial: sign-in** (`LoginPage.tsx`, `SignInButtons.tsx`). The Mac signs in with the installation's address, email and password, and the two-step code or a recovery code; the session asks for a pairing code and pairs the Mac, then ends (`Mac/Views/MacWelcomeView.swift`). Still missing:
  - "Continue with <provider>" buttons (OIDC, SAML, GitHub), auto-redirect to the last provider used, the `sso_error` message; an account that signs in only through a provider can pair the Mac only with a pasted pairing link;
  - providers-only mode;
  - the six-digit field submitting on its own.
- **Missing: first-run setup** (`SetupPage.tsx`):
  - a setup token (filled from `#token=`);
  - name, email, password, confirm;
  - Create Account, which leads to the welcome steps.
  - An installation that has not been set up cannot be connected from the app.
- **Missing: invite acceptance** (`InvitePage.tsx`, `/invite/:token`):
  - The invitation preview.
  - The invalid states: no longer valid, bad link.
  - Signed in as the invited address → Join.
  - Signed in as another address → explanation and Sign Out.
  - An account already exists → sign in and come back.
  - New account → the provider "Join with …" buttons, or the form (name, password, Create Account and Join).
  - The https invite link does not open the app.
  - Partial equivalent: invitations to the account's own address can be joined or declined from the workspace menu.
- **CLI login** (`CliLoginPage.tsx` vs `Settings/SetCLIPane.swift`): near parity.
  - **Missing:** the "(this network)" marker (`requestedFromHere`) and the warning paragraph ("Only approve if you just ran servera login yourself…").
  - **Missing:** the `/cli-login?code=` URL entry. The CLI opens a browser there; the app is reachable only by hand.
  - *Mac note:* Approve calls `OwnerCheck.confirm`, which must work with Touch ID or the login password.
- **Welcome / setup checklist** (`WelcomePage.tsx`, `SetupChecklist.tsx`, `OffsiteNotice.tsx`):
  - **Partial: the steps hold no controls.**
    - The web embeds the real controls in each step: TwoStepCard, Destination + RecoveryKit, NotificationsSection, CloudflareSection, GitHubSection.
    - The iPhone shows only an "Open Settings → <pane>" button. That button pushes the Settings list, not the pane.
    - The Security, Backups and GitHub steps cannot be completed in the app.
  - **Missing:** the first-run `/welcome` entry right after setup.

## 18. Keyboard shortcuts and command palette

### 18.1 Shortcuts listed in the web's Keyboard Shortcuts dialog (`app/ShortcutsDialog.tsx`)

| Keys | Action |
|---|---|
| ⌘K (Ctrl+K elsewhere) | Add an app, database or bucket, or go to a service |
| Esc | Close the inspector or a dialog |
| 1–7 | Switch sections in the inspector |
| ? | Show keyboard shortcuts |

The dialog opens with `?` (outside text fields) or from the account menu's "Keyboard Shortcuts".

### 18.2 Further shortcuts in the code, not in the dialog

| Keys | Where | Action | Web source |
|---|---|---|---|
| ⌘K | Outside a project | Global search: projects, services, places, New Project, Import from Railway | `app/HomeBar.tsx` |
| ⌘K | Inside a project | Command palette (toggle) | `features/project/ProjectPage.tsx` |
| ⇧↵ | Project canvas, with changes waiting | Deploy all pending changes (not while typing or with a dialog or menu open) | `features/project/PendingChangesBar.tsx` |
| Esc | Canvas | Close the service inspector | `ProjectPage.tsx` |
| Esc | Volume panel | Close it | `features/volume/VolumePanel.tsx` |
| Esc | Deployment sheet | Close it | `features/service/DeploymentsTab.tsx` |
| 1–N | Service inspector | Switch to tab N | `features/service/ServicePanel.tsx` |
| / | Projects page | Focus the project filter (Esc clears it and leaves) | `features/projects/ProjectsPage.tsx` |
| / | Service Settings tab | Focus the settings filter (Esc clears it) | `features/service/SettingsTab.tsx` |
| / | Service log viewer (Logs tab, deployment logs) | Focus the log filter (Esc clears it) | `features/service/LogViewer.tsx` |
| / | Project Logs page | Focus the search | `features/logs/SearchBox.tsx` |
| ↑ / ↓, Tab or Enter, Esc | Log search suggestions | Move, complete a tag, close | `features/logs/SearchBox.tsx` |
| ↑ / ↓, Enter or Tab, Esc | Variable `$` reference completion | Move, insert, close | `features/variables/ReferenceInput.tsx` |
| ↑ / ↓, Enter, Esc | Root directory / watch-path suggestions | Move, pick, close | `features/service/settings/useSuggest.ts` |
| Esc | Variable inline edit | Cancel | `features/variables/VariablesEditor.tsx` |
| ⌘S | Function code editor | Save and deploy | `features/functions/CodeEditor.tsx` |
| ⌘F, ⌘Z / ⇧⌘Z, Tab | Function code editor | CodeMirror find and replace, undo and redo, indent | `features/functions/CodeEditor.tsx` (`searchKeymap`, `historyKeymap`, `indentWithTab`) |
| ⌘↵ | Database query view | Run the query | `features/database/QueryView.tsx` |
| ⌘↵ / Esc | Mongo document editor | Save / cancel | `features/database/MongoData.tsx` |
| Tab | Compose file editor | Insert two spaces | `features/compose/ComposeImportPage.tsx` |
| Enter / Esc / Backspace on an empty field | New Project palette | Deploy a typed image or URL / go back a level | `features/new/NewProjectPage.tsx` |
| Backspace on an empty field | Project palette sub-forms | Back to the list | `features/project/CommandPalette.tsx` |
| ↑ / ↓, ↵, Esc | Every cmdk palette and picker | Navigate, select, close | `cmdk` (palettes, project/environment pickers, `RepoPicker`) |
| Space / Enter | Review Changes and Sync rows | Toggle a service or setting | `ReviewChangesDialog.tsx`, `SyncEnvironmentDialog.tsx` |

### 18.2a What the Mac has

| Keys | Action |
|---|---|
| ⌘K | Command palette of the project in front (Add, Go to Service, sections) |
| ⌘N | The palette's Add group: a new service |
| ⇧⌘N | New Project |
| ⌥⌘N | New window |
| ⌘1–⌘4 | Architecture, Observability, Logs, Settings |
| ⌥⌘1–⌥⌘9 | The service panel's tabs, in order |
| ⌘R / ⌃⌘R | Redeploy / restart the service in the panel |
| Esc | Close the service panel |
| ⇧⌘R | Reload what the window shows |
| ⇧⌘P, ⌥⌘S, ⌥⌘A | Go to Projects, Servers, Agents |
| ⌘, | Settings window |
| ⌘S, ⌘F | Deploy a function's code; find in it |
| ⌘↵ | Run a database query |
| ⌘+ / ⌘− / ⌘0 | Terminal type size |

Missing from 18.1 and 18.2: `?` (the shortcuts dialog), ⌘K outside a project, ⇧↵ (deploy pending changes), bare 1–7 in the panel, every `/` focus shortcut, the arrow-key suggestion lists (log search, `$` references, folders and watch paths), Esc for inline variable edits, the volume panel and deployment sheet (they close with the sheet's own Cancel/Done), ⌘↵/Esc in the Mongo editor, Space/Enter toggles in Review Changes and Sync.

### 18.3 Command palettes

**A. Project command palette** (the Mac has it: ⌘K, or ⌘N for its Add group only; `Mac/Views/MacCommandPalette.swift`) (`features/project/CommandPalette.tsx`, ⌘K inside a project, or "Find" / "Add" over the canvas). The placeholder reads "Add an app, database or bucket, or go to a service".

It is searchable with fuzzy matching (`lib/paletteFilter.ts`) and keyword aliases, and its footer reads "↑↓ navigate · ↵ select". Groups:

1. **Apps**
   - From a Git Repository: "Builds every push". Opens a form with a repository picker, branch, root directory and service name, then Create and Deploy.
   - From a Container Image: "Any registry". Image and service name, then Create and Deploy.
   - A Function: "Code written here, no repository". Runtime and template (`NewFunctionForm`); opens on its Code tab.
   - A Cron Job: "A repository or image on a schedule". A Repository | Image switch, a schedule with presets, then Create Cron Job.
   - From a Docker Compose File: "Every service at once". Opens `/import/compose?project=…`.
2. **Databases**: every template with its newest version and a license badge (copyleft or source-available in warning colour). Earlier majors appear once the user searches.
3. **Templates**: five stacks; the whole catalog once the user searches ("Type to search all N templates").
4. **Storage**: Bucket ("S3-compatible object storage, one bucket per environment").
5. **Go to service**: every service on the canvas.

Mac gaps against it:
- Databases and Templates are one row each that opens the catalog sheet, rather than every database and template in the palette.
- **"From a Docker Compose File" is missing** (and does nothing in the iPhone's + menu).
- No fuzzy matching or keyword aliases: a plain substring match on the title and the line under it.
- No Backspace-to-go-back sub-forms: each Add row opens the same form sheet as the + menu.

**B. Global search** (`app/HomeBar.tsx` `GlobalSearch`, ⌘K outside a project). The placeholder reads "Go to a project or service". Groups: Projects, Services (across all projects), Go to (Projects, Servers for admins, Agents, Settings), Create (New Project…, Import from Railway…). Mac: missing; the sidebar and the Go menu cover the places only.

**C. Pickers built on the same palette**:
- the project picker: "Find a project…", plus New Project. Missing on the iPhone.
- the environment picker: "Find an environment…", plus Sync From… and New Environment. On the iPhone it is a menu without search.
- `RepoPicker` / `BranchPicker`: "Find a branch". The iPhone branch picker has no search.

**D. New Project palette** (`features/new/NewProjectPage.tsx`): "Describe your project, or paste a repository or image". The iPhone has it (`Home/HomeNewProject.swift`), apart from the keyboard handling listed in 18.2.
