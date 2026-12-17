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
> - Approve `servera login` on a computer with the code it shows
>
> The app needs a Servera installation (servera.build). It talks only to your installation, and
> to the project's notification relay when you turn notifications on.

**Keywords (100):** paas,deploy,self-hosted,servers,docker,devops,postgres,hosting,monitoring,logs,cloud

**Support URL:** https://servera.build/support
**Privacy policy URL:** https://servera.build/privacy

Both pages are in the main repository's `www/` and run as a Servera service on the project's own
installation.

## App privacy

**Data not collected.** The app keeps its device token in the Keychain and talks to the user's own
installation. With notifications on, the relay holds the phone's push token and a hash of a grant;
notifications pass through it sealed (ADR 0077). Nothing is sent to the project otherwise: no
analytics, no crash reporting beyond what Apple collects for the developer.

## App Review

The app does nothing without an installation, and pairing uses a QR code that works once, for two
minutes. Review uses the demo inside the app instead ([demo.md](demo.md)).

**Review notes:**

> Servera is a companion to a self-hosted server platform: it pairs with the user's own
> installation by scanning a code from its web dashboard. To review without one, tap
> **Try the Demo** on the first screen. It shows a sample installation with three projects and
> every screen of the app; it needs no account or network, and actions that would change something
> say that it is a demo. **Leave Demo** in the account menu (the round initial at the top) returns
> to the first screen.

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

App Store Connect holds version 1.0 in Prepare for Submission; the app builds as 0.1.0
(`MARKETING_VERSION` in `project.yml`). The first App Store build sets it to 1.0.
