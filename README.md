# Servera for iPhone and iPad

The companion app for [Servera](https://github.com/servera-build/servera), the self-hosted platform
for apps and databases. Pair it with your installation from a QR code and keep an eye on your
projects: every project and its services, how each one is doing, on an iPhone, an iPad or an
iPhone Duo.

It looks like the dashboard on purpose: the same tokens, cards and canvas, in light and dark.

## Pairing

On the dashboard, open **Account → Phones → Connect a Phone** and scan the code with the camera
or with the app. The phone gets a device token of its own; unpair it from the same list or from the
app. See [ADR 0075](https://github.com/servera-build/servera/blob/main/docs/adr/0075-iphone-app-and-push-relay.md).

## Links

Every place in the app has an address, which a notification carries and a link can open:

```
servera://open?installation=<id>&project=<id>&environment=<id>&service=<id>&tab=deployments&deployment=<id>
```

Everything after `installation` is optional: the app goes as far as the link names.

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
