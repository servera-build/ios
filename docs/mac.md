# Servera for Mac

A native macOS app (SwiftUI on macOS, not Mac Catalyst) built from the iPhone app's code: the
`ServeraMac` target in `project.yml`. It does what the iPhone app does, in a Mac window; what the
web dashboard has beyond that is listed in [mac-parity.md](mac-parity.md).

Requires macOS 26 or later. Bundle identifier `build.servera.mac`, distributed outside the App Store
as a Developer ID–signed, notarized disk image.

## How it is put together

- **Shared code.** The target compiles `Servera/` and `Shared/` as the iPhone app does, minus the
  iPhone's app entry (`App/ServeraApp.swift`), Live Activities (`Model/DeployActivities.swift`) and
  its tab shell (`Views/InstallationView.swift`). The few iOS-only pieces inside shared files are
  fenced with `#if os(iOS)`: the QR scanner, the terminal's key bar, the function editor's UIKit
  text view, a navigation bar's look.
- **`Mac/Compat/`** says in AppKit's words the UIKit names the shared code uses (`UIColor`'s dynamic
  colours, `UIImage`, `UIPasteboard`, a keyboard type, a navigation bar's title mode), and holds the
  Mac's own terminal host (SwiftTerm's Mac view) and function editor (an `NSTextView` with a line
  number gutter).
- **`Mac/App/`** is the app: its scenes (the main window, project windows, the menu bar item), the
  menu commands and keyboard shortcuts, links and notifications.
- **`Mac/Design/`** is the dashboard's design system for the Mac: tokens and icons generated from
  the dashboard, and its components ([design.md](design.md)).
- **`Mac/Shell/`** is the window: its sidebar (the workspace, Projects, Servers, Agents, Settings, the
  projects, the account), its toolbar items and the project's pickers and popovers, all in the
  dashboard's visual language.
- **`Mac/Screens/`** holds the screens rebuilt on those components: Projects, New Project, Settings,
  the service panel, its Overview and the deployment row. **`Mac/Views/`** holds the rest of the
  Mac's own views: the sign-in screen, the project's detail, the ⌘K palettes (floating over the
  window, as Spotlight does), the service's logs, This Mac and the menu bar's status.
- **Shared screens with a Mac body.** Where a screen is shared with the iPhone (the settings panes,
  project settings, deployments, logs, servers, agents), its `body` picks a `macBody` under
  `#if os(macOS)` and keeps the iPhone's as it was. The form kits (`Servera/Views/Kit/Form.swift`,
  `SetKit.swift`, `ProjKit.swift`, `SvcKit.swift`) draw the dashboard's rows on the Mac; `KitInset`
  holds the measures that differ (a setting row's 24 points, a list row's avatar), and
  `dsPageLeading()` gives a page's system-sized text the dashboard's line box (1.45 of the size).
- **`Mac/Model/LiveNotifier.swift`** asks each paired installation for its projects every 20
  seconds. It feeds the menu bar, and for an installation whose notifications are not on (below)
  it posts a local notification when a deploy goes live, fails or is held back, or a service crashes. Once they
  are turned off in Settings it says only how a deploy started on this Mac ended.
- **Notifications** come as the iPhone's do (ADR 0077, and 0082 in the main repository): through
  the relay, sealed to a key only this Mac holds, delivered by Apple even while the app is closed.
  `ServeraMacNotifications` (`build.servera.mac.notifications`) opens them. Settings →
  Notifications has the switch for this Mac first; **What it gets** lists the installation's catalog
  with a switch for each kind and a test. macOS is asked for permission when the switch goes on.

A shared view that needs a Mac hook reads it under `#if os(macOS)`: the service panel offers
itself to the Service menu, the add menu opens the form the palette asks for, and the terminal and
the function editor live inside the panel. Some things the Mac needs that the iPhone does not yet
(the bucket Overview, cron runs, the HTTP log, the change stream) are built for both but switched on
for the Mac only, so the iPhone 1.0 behaves as it did.

Three Mac rules worth knowing before changing the shell:

- **Menus read the window in front when they run.** SwiftUI keeps a menu item's action from the
  render that made it, so a `@FocusedValue` captured at launch stays nil. Each window offers its
  main view, project and service to `MacActive` (`Mac/App/MacCommands.swift`), and the commands ask
  it for the key window's.
- **Nothing is presented from a toolbar item.** A sheet, popover or dialog attached to a toolbar
  item never shows on the Mac. The toolbar's add menu, the project bar's buttons and the environment
  menu forward to a hidden instance of themselves in the window's content (`presents: true`), which
  shows the form, panel or sheet; a server's actions sit in its page.
- **Links go to the main window in front.** The scenes take no external events
  (`handlesExternalEvents(matching: [])`); the app delegate hands every URL to `MacLinks`, which
  opens a main window when none is open, and only the front one follows it.

Live updates: `Servera/Model/LiveChanges.swift` follows `GET /changes`; screens that poll call
`LiveChanges.wait(live, seconds:, project:)`, which sleeps as before where no `LiveChanges` is in
the environment (the iPhone) and waits for a change that touches the project on the Mac.

## Dropping a folder

A folder or a `.zip` dragged onto the projects page, a project card or a project's canvas becomes a
project or services in one (ADR 0083 in the main repository, `docs/guides/drop-a-folder.md`):

- `Mac/Views/Drop/MacFolderDrop.swift`: the drop zone, its motion (springs) and the liquid, drawn
  by `Mac/Design/MacLiquid.metal` as one distance field;
- `Mac/Model/Drop/MacDropArchive.swift`: reading a folder or a zip and packing a gzipped tar, in
  Swift (the app is sandboxed: no `tar` or `ditto`);
- `Mac/Model/Drop/MacDropPlan.swift`: what the folder becomes; `MacDropRun.swift`: creating it and
  uploading each service's files; `Mac/Views/Drop/MacDropReview.swift`: the plan and its progress.

The Metal file needs Xcode's Metal toolchain (`xcodebuild -downloadComponent MetalToolchain`).

## This Mac as a server

Servers → This Mac → **Use This Mac** makes the Mac a server of the installation, behind a router
(ADR 0088 in the main repository; its guide is "Servera on your own computer").

- `Host/`: **Servera Host**, a command-line tool embedded in `Contents/MacOS/ServeraHost`, registered
  by the app as a launch agent with `SMAppService` (`Host/build.servera.vm.plist`, copied to
  `Contents/Library/LaunchAgents`). It is sandboxed, as macOS requires of a sandboxed app's agent,
  with the virtualization and network entitlements. It runs one Linux VM with Lima, joins it with the
  installation's join command, starts it at login, holds a power assertion while it serves, and
  stops it from inside (Docker, then `poweroff`): a sandboxed helper cannot signal what an earlier
  run of itself started. Its state is `state.json` in Lima's home, in its container.
- `HostShared/HostProtocol.swift`: the XPC protocol and the JSON status both sides read; every field
  may be missing, so an app and a helper of different versions still talk.
- `Mac/Model/HostClient.swift` registers the helper and calls it; `Mac/Screens/MacThisMac.swift` is
  the section and the resources dialog.
- **Lima** is fetched by `scripts/fetch-lima.sh` (a pinned version, checked against its SHA-256
  sums, `limactl` made universal with `lipo`, cached in `~/Library/Caches/servera-build`) into
  `build/lima`, and the build's **Embed Lima** phase (`scripts/embed-lima.sh`) copies it into
  `Contents/Resources/lima` and signs `limactl` with `Host/limactl.entitlements`. To update Lima,
  change the version and both sums in `fetch-lima.sh`.
- The helper's bundle identifier, `build.servera.vm`, is short on purpose: it names the container
  that holds Lima's Unix sockets, whose paths may not pass 104 bytes.
- After rebuilding, the running helper is the old one: `launchctl kickstart -k gui/$(id -u)/build.servera.vm`.
  Its VM, cache and state are in `~/Library/Containers/build.servera.vm`; **Remove** in the app
  deletes the VM and unregisters the helper.

## A whole installation on this Mac

**Use This Mac** on the first screen makes a private installation in the helper's VM (ADR 0099 in
the main repository). A Mac is either this or a server of another installation, never both.

- `Host/HostInstallation.swift` does the steps: Linux downloaded, the VM made and started, the
  installer run inside with `--private`, the dashboard answering. Each step looks whether it is done
  before doing it, so a helper that was killed goes on when launchd starts it again.
  `Host/HostDownload.swift` downloads with ranges and continues a part file.
- A mark beside the VM's disk says that it holds an installation. Only **Remove** deletes such a VM;
  losing `state.json` does not.
- The dashboard and the apps are forwarded to two free ports of the Mac's loopback, from 4081 and
  4080 up. They can change at a start; the app takes them from the helper's status.
- `Mac/Model/MacHome.swift` is the app's side: it follows the helper, creates the owner's account with
  the setup token, pairs the Mac and keeps the recovery keys in the Keychain.
  `Mac/Entrance/` holds the screens until then ([design.md](design.md#the-entrance));
  `Mac/Screens/MacHomeGate.swift` stands in the window's place while the installation is stopped, and
  Settings → This Mac (`Servera/Pages/Settings/ThisMacPane.swift`) shows what the VM may use, keeps
  the Mac awake, stops the installation and removes it.
- `Installation.local` marks this installation in the app: its addresses open under `.localhost`.

### Trying it without touching the real helper

The `DebugHost` configuration builds **Servera Dev**, whose helper has its own label and container
(`build.servera.vmd`), so the released app's VM on the same Mac is left alone. Never try the
helper with another configuration on a Mac that serves.

```sh
xcodebuild -project Servera.xcodeproj -scheme ServeraMac -configuration DebugHost -derivedDataPath build/mac-host build
```

`-macInstall "<installer URL>|<images URL>|<version>|<names service URL>"` installs from a local web
server instead of the newest release. `SERVERA_FORGET_STATE` in the development helper's environment
(`launchctl setenv`) makes it start without its state file; unset it afterwards. **Remove** in the
app takes the VM and the helper's registration away.

## Signing in

The Mac pairs with an installation as a phone does (ADR 0075), in one step: the person's address,
email and password (and the two-step code) start a session; the session asks for a pairing code, as
the dashboard's Account → Phones → Connect does; the code becomes the Mac's device token, kept in
the Keychain; the session ends. The password is never stored. A pasted `servera://pair` link works
too, as does Try the Demo. Unpair from the account menu at the foot of the sidebar or from Settings → This Mac.

## Building and running

```sh
xcodegen generate
xcodebuild -project Servera.xcodeproj -scheme ServeraMac -configuration Debug -derivedDataPath build/mac build
open build/mac/Build/Products/Debug/Servera.app
```

Every configuration signs with the team's Developer ID certificate, so a development build and a
release read the same Keychain items. A development installation answers on
`http://servera.localhost`, which the app allows without TLS.

A Debug build takes launch arguments to open a place without a pointer, for screenshots and checks
(`Mac/App/MacDebug.swift`): `-macSignIn "url|email|password"`, `-macNav projects|servers|agents|project:<name>`,
`-macSection`, `-openLink servera://open?…`, `-macAppearance dark|light`, `-macSize 900x600`,
`-macSettings <pane>|thisMac`, `-macPalette add|all`, `-macNewProject YES|compose`, `-macEnvSheet new|sync`,
`-macCompose "<yaml with \n>"`, `-demo YES`. For side-by-side checks with the dashboard,
`-macStore <name>` keeps the run's installations apart from other development builds and
`-macIgnoreMouse YES` lets the real pointer pass, so captures show no hover; `-openLink` also takes a
dashboard address of a paired installation (`http://localhost:8080/projects/<id>?service=<id>`).

### UI tests

`ServeraMacUITests` walks the frame through the demo, so no installation is needed: closer and back
by Esc, ⌘↑, ⌘[ and the path, every place and every pane of Settings, Search, the state and Add. The
run keeps a list of installations of its
own (`-macStore uitest`), so the Mac's own pairing stays as it was. XCUITest takes the pointer and
the keyboard while it runs, and the first run asks for Automation Mode (an administrator's password).

```sh
xcodebuild -project Servera.xcodeproj -scheme ServeraMac -derivedDataPath build/mac-test test
```

The tests run in the `DebugHost` build, under names of its own, never as the installed app.
`ServeraMacTests` (words, numbers, addresses, and a walk through every page of the demo inside the
app) needs neither the pointer nor a window in front: add `-only-testing:ServeraMacTests`. `-macMenu YES` shows the menu bar's menu alone in a window.

`-macDrive "<steps>"` drives the window with events without XCUITest: `wait:2`, `click:x,y` and `drag:x1,y1,x2,y2` (in the
main window's content, top left origin, delivered to whichever of the app's windows is on top
there), `scroll:x,y,dx,dy[,1 for ⌘]`, `key:cmd+k`, `key:shift+return`, `type:text`, and the posted
`move:x,y`, `hidclick:x,y` and `hidreturn`, which go through the window server (hover needs them).

## Sandbox and hardened runtime

The app runs in the App Sandbox with the hardened runtime. It asks for outgoing network connections
(the API, event streams and the terminal's WebSocket) and read and write access to files the person
picks (a logo, a saved log or key); the Keychain needs no entitlement for the app's own items. Push
(`com.apple.developer.aps-environment`, production) and a Keychain group shared with the
notification extension (`build.servera.shared`, for the notification keys only; device tokens stay
in the login keychain) come from Developer ID provisioning profiles: "Servera Mac Developer ID" for
the app and "Servera Mac Notifications Developer ID" for the extension, made for the Developer ID
certificate in the team's developer account and installed in `~/Library/MobileDevice/Provisioning
Profiles`. They expire with the certificate and are made again with it. A Debug build needs them
too. Sparkle's installer runs as its own service outside the sandbox; the app
may look it up by name (`build.servera.mac-spks`, `-spki`), and Servera Host by its own
(`build.servera.vm`): the temporary exceptions it has.

## Installing

People download `Servera.dmg` from the newest release,
`https://github.com/servera-build/ios/releases/latest/download/Servera.dmg`, open it and drag
Servera to Applications. It needs macOS 26 or later. The app and the disk image are notarized, so
Gatekeeper opens them without a warning. This repository's releases are the Mac app's only: the
iPhone app ships through the App Store, so *latest* is always the newest Mac build.

## Updates

The app updates itself with [Sparkle](https://sparkle-project.org) 2. It checks
`appcast/mac.xml` on this repository's `main` (`SUFeedURL`) once a day, and **Servera → Check for
Updates…** checks at once. An update is installed only when its EdDSA signature matches
`SUPublicEDKey` in the app's Info.plist; the DMG is also notarized, so it passes Gatekeeper. Debug
builds never check, unless launched with `-macUpdates YES`; `-macCheckUpdates now` then checks as the
menu does, and `-macCheckUpdates background` as the daily check does, downloading the update and
installing it when the app quits. A Debug build with `CURRENT_PROJECT_VERSION=2` updated itself to
the published 1.0 (3) that way, through the sandboxed installer.

The private key signs every update. It lives in the release Mac's login Keychain (account
`servera-mac`) and, exported, in `~/.servera-sparkle/servera-mac.ed25519`; keep a copy in the team's
password manager. **Lost, the installed apps can no longer be updated**: a new key needs a build
people download by hand. Never commit it. Sparkle's `sign_update` and `generate_keys` (from the
Sparkle release the app uses) are kept in `~/.servera-sparkle/bin`.

## Releasing

`scripts/mac-release.sh` archives the Release build, exports it with Developer ID, checks the
signature and the hardened runtime, notarizes and staples the app, builds `Servera.dmg` (the app and
a link to Applications), signs, notarizes and staples the disk image, and checks both with Gatekeeper
(`spctl`). The result is `build/mac-release/Servera.dmg`.

Notarization needs App Store Connect API credentials, given either as a keychain profile made once:

```sh
xcrun notarytool store-credentials servera-notary --key <AuthKey_ID.p8> --key-id <ID> --issuer <issuer>
NOTARY_PROFILE=servera-notary scripts/mac-release.sh
```

or as `NOTARY_KEY` (the `.p8` path), `NOTARY_KEY_ID` and `NOTARY_ISSUER`. `SKIP_NOTARIZE=1` builds and
signs only. Nothing is uploaded to App Store Connect or TestFlight. Bump `MAC_MARKETING_VERSION` and
`MAC_PROJECT_VERSION` in `project.yml`'s settings for each release (the app and its notification
extension share them): Sparkle compares
the build number.

`scripts/mac-publish.sh` then publishes it: it signs the DMG for Sparkle, creates the GitHub
release `mac-v<version>-<build>` with `Servera.dmg` (marked latest), checks that the file downloads,
puts the build at the top of `appcast/mac.xml`, and commits and pushes the appcast. Installed apps
see the update from then on.

The disk image's window shows the app and Applications over the dashboard's dot field: the
Servera mark rising from the bottom as dithered dots, the entrance's and New Project's backdrop
(`MarkField` in the web dashboard), with an arrow drawn in the same dots. Finder shows a still
image, so it is one frame of the web's animation, in the dark theme. Finder draws a window with a
background picture as in light mode whatever the Mac's appearance, and writes the names in black,
so each name sits on a light plate drawn under its icon; the window looks the same in light and dark
appearance. (Only a window with no picture follows the appearance.)
`tools/mac/dmg-background.html` draws it,
`tools/mac/make-dmg-background.sh` renders it with headless Chrome into `Mac/DMG/background.tiff`,
and `scripts/dmg-settings.py` places the icons for [dmgbuild](https://pypi.org/project/dmgbuild/),
which the release script installs in `build/dmgbuild-venv`. Keep the icons' places (y = 160) the same
in both files.

The app icon is the iPhone's art set in the macOS icon grid: `swift tools/mac/make-icon.swift
Servera/Assets.xcassets/AppIcon.appiconset/icon-1024.png Mac/Assets.xcassets/MacIcon.appiconset`
makes every size again.
