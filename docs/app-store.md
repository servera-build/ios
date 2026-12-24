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

Eighteen pictures, PNG without transparency, in `app-store/screenshots/`:

| Folder | Size | Device |
| --- | --- | --- |
| `iphone-6.3/` | 1206 × 2622 | iPhone 17 Pro, upright |
| `iphone-duo/` | 2853 × 2007 | iPhone Duo, open, sideways |
| `ipad-13/` | 2752 × 2064 | 13-inch iPad, sideways, set to Full Screen Apps so no window grip shows |

Black, a two-line headline over the whole device, the lead-in in gray and the point in white, no
caption. One idea each, in the same order on every device:

1. **Your servers, in your pocket.** (iPad: wherever you are.) A project's map.
2. **Know the moment it breaks.** A notification: the api is out of memory.
3. **Every deploy, on your Lock Screen.** The Live Activity of a deploy.
4. **Something wrong? Fix it from anywhere.** The api of the second picture, with what to do.
5. **Logs, as they happen.** A service's logs; on the iPad, the whole project's.
6. **Status at a glance.** The widget: medium on the iPhone, large on the others.

### Making them again

Everything shown is the demo (`docs/demo.md`) in a development build on a simulator.

1. Install the build, then `tools/store/demo.py <simulator id> tall|wide [down]`. It writes over the
   demo inside the installed app only: cards placed for the screen (`tall` for the iPhone, `wide` for
   the others), short addresses, and with `down` an api that ran out of memory two minutes ago, for
   the fourth picture. Installing the app again undoes it.
2. Set the status bar: `xcrun simctl status_bar <id> override --time "2023-09-12T09:41:00.000+02:00"`
   with full bars, and a full battery that is not charging. The date needs its milliseconds and
   offset, and must be this one: the Lock Screen reads the weekday as in 2000 and the iPad's status bar
   in the year given, and 12 September is a Tuesday in both.
3. Make the app's clock agree, so that logs end at 9:41: launch it with `SIMCTL_CHILD_TZ=GMT±HHMM`,
   the offset at which it is 9:41 now.
4. Open each place: `-demo YES -look dark` with `-at "/projects/storefront"`,
   `"/projects/storefront?service=api"`, `"/projects/storefront?service=web&tab=logs"` or
   `"/projects/storefront/logs"`. `-notifyDemo "api is down|Out of memory · storefront"` posts a
   notification eight seconds later, `-activityDemo building` starts a Live Activity; lock the
   simulator for both. For the widget, a Home Screen without test apps and without Calendar, whose
   icon keeps the real date.
5. Capture with `xcrun simctl io <id> screenshot` (`--display=3` for the Duo's inner screen) as
   `p1.png` … `p6.png` (iPhone), `d1.png` … (Duo) and `t1.png` … (iPad) in one folder.
   `tools/store/nocarrier.py` takes a carrier's name off a Lock Screen.
6. `python3 tools/store/screenshots.py <folder>` composes all eighteen, with `compose.py` for the
   iPhone and `compose_any.py` for the others. The headlines are in it.

## Header and search result artwork

The picture over the product page and the one in search results, in `app-store/artwork/`. Not the app
but the world of its map: service cards in depth over the dotted grid, dashed lines running in to the
glowing mark, and "Your servers, in your pocket." under it.

| File | Use | Safe area: x, y, width, height |
| --- | --- | --- |
| `universal-5244x2950.png` | Header and search result, one file for both | 1921, 660, 1402, 962 |
| `header-3840x1646.png` | Header | 1097, 493, 1646, 661 |
| `search-3840x2560.png` | Search result, largest | 836, 765, 2168, 1030 |
| `search-1920x1280.png` | Search result, smallest | the same, halved |

The sizes and safe areas are Apple's ([creative assets specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications)):
the mark and the words lie inside, the cards outside, where a device may crop them. Apple allows no
prices, addresses or marks of other platforms there, so the cards carry the app's own icons instead of
logos, and no address.

`python3 tools/store/hero.py` draws all four with headless Chrome, from the app's own icons and mark in
the sources; `--guides` outlines the safe areas, to look at only. When the card on the map changes, its
look is in the script's styles.

## Version

The app builds as 1.2 (`MARKETING_VERSION` in `project.yml`), as App Store Connect's version
in Prepare for Submission; raise `CURRENT_PROJECT_VERSION` for every upload.
