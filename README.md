# Servera for iPhone and iPad

The companion app for [Servera](https://github.com/servera-build/servera), the self-hosted platform
for apps and databases. Pair it with your installation from a QR code and keep an eye on your
projects: every project and its services, how each one is doing, on an iPhone, an iPad or an
iPhone Duo.

It looks like the dashboard on purpose: the same tokens, cards and canvas, in light and dark.

## Pairing

On the dashboard, open **Profile & security → Apps → Connect an App** and scan the code with the
camera or with the app (a Mac opens or pastes the link instead). The device gets a token of its own;
unpair it from the same list or from the app. An app already paired connects another the same way,
from its own Settings. See [ADR 0075](https://github.com/servera-build/servera/blob/main/docs/adr/0075-iphone-app-and-push-relay.md).

## Settings that ask for the password

The account's sign-in, the backup destination and recovery kit, sign-in providers and pairing
another app ask a paired app to confirm the password (and a code with two-step sign-in on) first;
the confirmation holds for ten minutes ([ADR 0079](https://github.com/servera-build/servera/blob/main/docs/adr/0079-paired-apps-confirm-the-password.md)).
One place handles it, `Servera/Views/Settings/SetIdentity.swift`: a pane or sheet with
`.identityGate()` runs such requests through `IdentityGate.run`, which asks and sends the request
again. An account with no password is sent to the dashboard.

## Links

Every place in the app has an address, which a notification carries and a link can open:

```
servera://open?installation=<id>&project=<id>&environment=<id>&service=<id>&tab=deployments&deployment=<id>
```

Everything after `installation` is optional: the app goes as far as the link names.

## Notifications

Settings → Phone notifications turns them on for the installation in view
([ADR 0077](https://github.com/servera-build/servera/blob/main/docs/adr/0077-phone-notifications.md)):
the app asks Apple for a token, takes a grant from the relay ([servera-build/push](https://github.com/servera-build/push)),
makes an X25519 key for the installation and hands it the grant and the public half. The
installation seals each notification to that key; `ServeraNotifications`, the notification service
extension, opens it with the private half, which the app keeps in a Keychain group shared with it
(`Shared/PushBox.swift`).

- The relay's address is the `SERVERA_PUSH_RELAY` build setting, the project's own
  `https://relay.servera.build` by default; empty, notifications cannot be turned on. A
  development build takes `-pushRelay <url>` as a launch argument instead, for a relay run locally.
- `xcrun simctl push` hands a notification to the simulator without running the extension. To see
  what the extension makes of one, launch with `-pushCheck <base64 of the relay's payload>`: the app
  runs the same code and shows the result as a local notification.
- TestFlight and App Store builds need the Push Notifications capability on `build.servera.app` and
  an App ID for `build.servera.app.notifications`; automatic signing adds both on the first archive.

## The demo

**Try the Demo** on the first screen opens a sample installation answered from inside the app, for
App Review and for anyone curious ([docs/demo.md](docs/demo.md), with how to record it again).

## Live Activities

A deploy, redeploy or rollback started in the app shows on the Lock Screen and in the Dynamic
Island (`Activities/DeployAttributes.swift`, drawn in `ServeraWidgets`). The app hands the
activity's push token to the installation, which sends each new phase through the relay, so it
needs notifications on for that installation. Its state is the phase and when it began; the
service's name stays in the activity's attributes, on the phone. A development build takes
`-activityCheck <base64 of the relay's payload>` to apply what the relay would send, as the
simulator cannot receive it.

## Widgets

`ServeraWidgets` is a WidgetKit extension. **Status** (Home Screen small and medium, Lock Screen)
shows what the dashboard's status shows for the installation the app is on: operational, or the
projects with a failing service and the servers that are offline. It asks the installation itself
with the phone's device token, which the app keeps in the Keychain group it shares with its
extensions (`Shared/Keychain.swift`), with the list of installations beside it. The app asks the
widgets to look again when that list or the installation in view changes; otherwise they refresh
every 15 to 30 minutes.

## Building

Requires Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen generate
open Servera.xcodeproj
```

A development installation answers on `http://servera.localhost`, which the app allows without TLS.

## Template marks

The templates' marks are bundled as vector assets, drawn as the dashboard draws them. After templates
change in Servera, copy them in again:

```sh
scripts/sync-template-marks.py ../servera
```

A template the app does not bundle yet shows its mark anyway: the app fetches it from the
installation (`/api/v1/stacks/<key>/icon.svg`) once, draws it, and keeps it on disk.

## Tests

The UI tests drive the app against a running installation:

- `PairingUITests` pairs with the link in `PAIR_LINK` and opens a project;
- `ScreensUITests` walks a paired app and keeps a screenshot of each screen in `SHOTS`.

```sh
TEST_RUNNER_PAIR_LINK='servera://pair?…' TEST_RUNNER_SHOTS=/tmp/shots \
  xcodebuild test -scheme Servera -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

## License

Apache 2.0, as Servera itself.
