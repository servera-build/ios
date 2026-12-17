# App Store listing (draft)

What the App Store shows and what App Review needs, kept here so a release does not start from a
blank page. Nothing in it is live until a version is submitted.

## Listing

- **Name:** Servera
- **Subtitle (30):** Your servers, in your pocket
- **Category:** Developer Tools (secondary: Utilities)
- **Price:** free; no in-app purchases
- **Age rating:** 4+ (no objectionable content; the terminal reaches only the user's own containers)

**Promotional text (170):** Watch every project, service and server of your Servera installation,
redeploy with Face ID, and follow a deploy on your Lock Screen.

**Description:**

> Servera is the open-source platform you run on your own servers to deploy apps, databases and
> functions. This app is its companion: pair it with your installation by scanning the code your
> dashboard shows, and everything the dashboard has is with you.
>
> - Projects and their services on a canvas, as the dashboard draws them
> - Deploys and their logs, live; redeploy, roll back or stop with Face ID
> - Metrics, databases, variables, backups and settings
> - A terminal into a container, and the code of a function
> - Notifications for failed deploys, crashes and offline servers, sealed so only your phone can
>   read them
> - A deploy you start follows on your Lock Screen and in the Dynamic Island
> - A status widget for the Home Screen and the Lock Screen
> - Approve servera login on a computer with the code it shows
>
> The app needs a Servera installation (servera.build). It talks only to your installation, and
> to the project's notification relay when you turn notifications on.

**Keywords (100):** paas,deploy,self-hosted,servers,docker,devops,postgres,hosting,monitoring,logs,cloud

**Support URL:** https://servera.build/support
**Privacy policy URL:** https://servera.build/privacy

Both pages are in the main repository's `www/` and run as a Servera service on the project's own
installation.

## App privacy

**Identifiers → Device ID, not linked to the user, not used for tracking, purpose App
Functionality.** Everything else: not collected. With notifications on, the relay keeps the phone's
push token and a hash of a grant to deliver them; notifications pass through it sealed (ADR 0077).
Nothing else leaves the phone for the project: no analytics, no crash reporting beyond what Apple
collects for the developer. `Servera/PrivacyInfo.xcprivacy` says the same, and also gives the
reasons for the APIs Apple asks about: UserDefaults (CA92.1) and file timestamps (C617.1, from
SwiftTerm).

**In the app:** the privacy policy and the support page are linked on the first screen and in the
account menu, as App Review asks.

## App Review

The app does nothing without an installation, and pairing uses a QR code that works once, for two
minutes. Review uses the demo inside the app instead ([demo.md](demo.md)).

**Sign-in required:** off. The demo needs no account, and the app has no accounts of its own.

**Contact information:** the maintainer's name, phone and email, entered in App Store Connect only.

**Review notes** (pasted as they are):

> Servera is the companion app for Servera, an open-source, self-hosted server platform
> (https://github.com/servera-build/servera). The app has no accounts of its own: it connects to
> the user's own Servera installation by scanning a one-time code from that installation's web
> dashboard, valid for two minutes.
>
> To review without an installation, tap "Try the Demo" on the first screen. The demo is a sample
> installation built into the app, with three projects and every screen of the app. It needs no
> account, sign-in or network. Actions that would change something (redeploy, rollback, stop) ask
> for Face ID as they do on a real installation, then answer "This is a demo: nothing in it
> changes." To leave, open the account menu (the round initial at the top) and tap "Leave Demo".
>
> Permissions:
> - Camera: only to scan the pairing code.
> - Face ID: to confirm a redeploy, a rollback or a stop.
> - Notifications and Live Activities: alerts and deploy results from a paired installation, and a
>   Live Activity that follows a deploy started on the phone. They need a paired installation, so
>   the demo does not turn them on.
>
> The app creates no accounts and offers no purchases. Accounts live on the user's own
> installation and are managed from its web dashboard.
>
> The attached video shows the rest on a test installation: pairing, turning notifications on,
> a redeploy confirmed with Face ID, its Live Activity on the Lock Screen, and the notification
> when it went live.

**Attachment:** `docs/app-store/review/servera-review.mp4` (1 minute). It was recorded on a
simulator paired with a development installation (`make dev` in servera-build/servera), so no real
installation's address is in it: a user and workspace made for it, the demo's projects seeded with
`tools/demo/seed.py`, a pairing link opened with `xcrun simctl openurl` (the simulator has no
camera), and Face ID matched from the simulator. The web service started 15 seconds late for the
take, so the Live Activity shows each stage.

## Screenshots

`screenshots/iphone-6.3/` (1206 × 2622) and `screenshots/iphone-duo/` (2853 × 2007, the open
iPhone Duo held sideways) and `screenshots/ipad-13/` (2752 × 2064, a 13-inch iPad held sideways, set
to Full Screen Apps so no window grip shows): black, a two-line headline over the screen, the lead-in in
gray and the point in white, no caption. In order: the project canvas, a notification, a Live
Activity, a service with Redeploy, live logs, the widget.

They come from the demo on an iPhone 17 Pro simulator with the status bar at 9:41
(`xcrun simctl status_bar … override`), composed with `tools/store/compose.py <capture> <out>
"<lead-in>" "<point>"`, or for any size `tools/store/compose_any.py <capture> <out> <width> <height>
"<lead-in>" "<point>" [corner radius]`. On the Duo, `xcrun simctl io … screenshot --display=3` takes
the inner screen. A development build helps: `-demo YES` opens the demo, `-openLink` a place
in it, `-notifyDemo "title|body"` posts a notification eight seconds later, `-activityDemo <phase>`
starts a Live Activity. `tools/store/nocarrier.py` takes the carrier name off a Lock Screen capture.

## Version

The app builds as 1.0 (`MARKETING_VERSION` in `project.yml`), as App Store Connect's version
in Prepare for Submission; raise `CURRENT_PROJECT_VERSION` for every upload.
