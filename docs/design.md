# How the apps look and behave

The Mac app and the iPhone app are the dashboard, native. What Servera is, what each screen says and
which words it uses is written once, in
[experience.md](https://github.com/servera-build/servera/blob/main/docs/design/experience.md) of the
main repository. This page holds only what is the apps' own: which part draws what, and where a Mac
or a phone does better than a browser. Where the two disagree, experience.md wins.

**Less.** The craft is to say the most with the fewest things on screen. The first question asked of
any screen is *what is lost if this goes?* If the answer is nothing, it goes.

## One set of pages

Every page exists once, in SwiftUI, and serves both apps. It adapts to the room it has, not to the
machine it runs on: from 700 points of width it is the laptop's page (Mac, iPad, an unfolded phone),
below that the phone's.

| Folder | Holds |
|---|---|
| `Shared/` | What the widgets need too: colours, words, numbers |
| `Servera/Design/` | The parts every page is made of |
| `Servera/Frame/` | The bar, the way from one distance to the next, the state, what is open |
| `Servera/Pages/` | The pages, one folder per place |
| `Mac/Frame/` | Windows, the menu bar, keys |
| `Mac/` | What only a Mac can do: be a server, take a dropped folder, live in the menu bar |

## Three distances

Projects, a project, a service: one of them fills the window. You come closer to what you touch and
step back when you are done.

- **On a wide window** a card grows into its page: its ground opens from the card to the whole window
  while the page comes in on it, and what was around it moves past. Going back shrinks it into the
  card again. From one neighbour to the next it only changes over (`Frame/Approach.swift`).
- **On a phone** it is the system's zoom from the card, with the system's way back: a swipe from the
  edge, or the arrow.
- What is open is a `Place`, and a `Place` has an address, the dashboard's own. A link to the
  dashboard opens the same page here.
- **A window comes back where it was**, whatever ended the app (`Frame/ComingBack.swift`). A question, a
  shell, a search and the name of an open key are over with it. A page that ends the app as it opens is
  not come back to twice, a link or a notification goes first, and a window closed in the app switcher
  starts anew. What was deleted meanwhile gives way to the nearest place that still is.
- What a page learns once at a start tells of its change a second time when the new value is there
  (`didSet { … withMutation }` in `Route`, `Session` and the models): on iOS 27 a view can be drawn just before
  that, with the old value, and hears of nothing after it.
- In the background the frame keeps the width it had: there the system lays the window out for its
  pictures, on an iPhone Duo also for the screen that is off.

With less motion asked for, pages change over without growing.

## The bar

The dashboard's: where you are on the left, the places in the middle, on the right what is always at
hand. It has no ground of its own; what scrolls under it fades out.

- **On the Mac** its parts are the window's toolbar items, so the window is dragged by it, its
  buttons stand in line with it, and full screen works as in any app.
- **On a phone** the places float at the foot in one pill of glass, where the thumb is. The logo
  stands at the root only; everywhere else an arrow stands in its place.
  A terminal has no pill: it would lie on the last lines and on the keys. Where the words do not fit,
  they scroll and fade at the edge, and the place in view is always there.
- Where a window is narrower than `Size.roomy`, an arrow stands for the names above the open one and the
  state is a dot with its count. An environment that is not the usual one then stands under the
  service's name, as it does wherever the path has no room for it (`isBrief`); a pull request is then its
  number. On a phone a project's name has it under it too, and its menu holds the environments.
- **The names win over the places.** These stand in the middle as long as the names before them are whole, and
  move aside where they are not. Where there is still too little, one name after the other gives way, at its
  end (`PathRow`): the title of a pull request, never its number, then the project's name, which keeps enough to
  be known by, then the environment's, and what is open last.
- What is short of room gives it up in this order: a menu's arrow, on a phone the picture before a
  name, the names, the places. Search, **+**, the state and the person always stay. A viewer has no **+**.
- Where Servera itself does not answer, the state says so in words at every width, "Cannot check"; where it
  is tight Search and **+** make room for them and for the name of what is open. What is on the page stops claiming anything (`isAway`): dots are grey
  and still, clocks stand (`Ticking`), a card has no coloured edge, and a service says when Servera last
  answered. Every unanswered question is asked about at once (`Silence`), then again every three seconds.
- Menus are the system's own, with words and no icons. One is ours: the person's on a Mac
  (`Mac/Frame/MacAccountMenu.swift`), which shows who it is, the appearance that is chosen and the
  installations, and is walked with the arrow keys like the menu bar's (`Mac/Views/MacMenu.swift`).
- The list behind the state, and Search, lie over the page on a wide window
  (`FloatLayer`) and are sheets on a phone. Behind Search and Add the page steps back (`dims`); a Mac's
  toolbar lies over the window's content and is darkened by itself (`UnderSearch`).
- A note (`Toasts`) shows once, in the layer that is in front. News nobody waits for (`news`) stays on the
  page: a dialog's buttons are never covered by it.
- A project on the list is told in a word beside its dot, and only when something is wrong or under way
  (`ProjectNote`, as in the dashboard's `projectNote.ts`); the edge of a service on its card says which one.
  The projects keep their order while someone looks at them.

## Pages

A page is a column in the middle: 656 points where it is read or set, 1,056 where cards or charts
stand side by side (the dashboard's 720 and 1,120 less their margins), the whole window for lines and tables. It has no title: the bar names it.

| Part | For |
|---|---|
| `Page(.column)` | A page's room, its margins and its scrolling |
| `Groups` and `Pane` | One grey ground with rows, and a heading only where two need telling apart |
| `Row` | One line: a title, and at its end a value, a control or a menu. `whole`: read to its end, as what is wrong is; on a phone its button stands under the words |
| `HostName` | An address, also within a sentence: never cut, it goes on in the next line between its parts |
| `WorkButton` | A button whose press takes a while: it takes one press at a time, and keeps its width while a spinner stands where its words were |
| `ActionRow`, `EmptyRow` | The line that adds something; the line that says there is nothing |
| `SettingsFrame` | A list of words and the chosen pane beside it; on a phone a list that leads to it |
| `Closer` | A page one step closer than the one it covers: a deployment, a terminal |
| `StateHead` | How something is, large, what else there is to know, and what to do. In one line where it fits, under each other where not |
| `EmptyState`, `PageError`, `SkeletonRows`, `Loaded` | Nothing yet, could not be read, on its way. `PageError` says what the server gave as the reason, and "Servera did not answer" only when nobody did (`Unread`) |
| `.dialog`, `.confirm` | A question or a form over the page: a sheet with the dashboard's inside, as high as what it says |
| `FormField` | A field with its name. `wants`: what it says when the button is pressed and it is still missing; only the first one speaks (`Wants`) |
| `Field`, `SwitchRow`, `Segmented`, `Choice`, `PickerButton` | Controls |
| `Trend` | One figure and its line |
| `TimeChart` | One or several figures over time, with a reading under the pointer or a held finger. `bare`: one line from edge to edge of its pane, with only its height and its ends named, as a volume has it |
| `LogView` | Lines of a log: it follows the newest, stays where someone reads, and scrolls thousands |

**A dialog has one way out.** A footer with Cancel has no X (`.dialogButton(leaves: true)` says that a
button closes it), nor has one with Done; one without has the X. Escape closes both. What went wrong is a line over its buttons
(`DialogNotes`), never a note over its fields, and it is gone with the next try.

**The largest text.** On a phone buttons as wide as the dialog grow with it, up to three lines, a picker takes the lines its value needs, and fields that stand side by side (`FieldRow`) go under each other. The bar
and round buttons keep their height.
A deployment then scrolls as a whole, down to its log; otherwise the log keeps its half of the page.

Never a pane in a pane, a border around a pane, an icon on a tinted tile, or a sentence that explains
what the title says.

## Surfaces

A colour depends on what it lies on. `.foregroundStyle(.surface2)` asks for the second surface *here*:
on the window's ground it is one grey, on a pane the next, in a dialog another. `Pane`, `.dialog` and
`FloatLayer` say what they are (`.onPane()`, `.onOver()`), and what stands on them follows. The values
are the dashboard's: `scripts/sync-design-tokens.py ../servera` reads its stylesheet and writes
`Shared/DesignTokens.generated.swift`. Never write a colour, a corner or a shadow by hand.

Code has the dashboard's colours wherever it is read or written. `Syntax` (`Servera/Design/Syntax.swift`)
is its `web/src/lib/syntax.ts`, rule by rule, with the same tests: change both together. `CodeText` shows
it, `CodeInput` and `CodeLine` are fields for it, and `TextArea`, `SettingField`, `TextSetting`,
`FormInput` and `Row.code` take its language. Only attributes change, never the text. A value behind dots
is not read at all. A line ends without a hyphen, which would read as part of the value: join two coloured
texts with `inked` and `+`, not inside the words of another text. A value of several lines among others reads
on in one (`inOneLine`), and is coloured before that: a comment ends with its line. A command gets the
keyboard without emoji, an address too (`ascii`). On the Mac each field of code has its own undo: text views
share their window's, and ⌘Z would change a field that was left and saved.

A text view or field of the system's own that is given its text by the page asks `Echo` before it puts it in:
while someone types fast, an update can come with the text of a letter ago.

Glass is for what floats over moving things: menus, the pill of places. Everything else is opaque.

## Text

`.type(.body)`, `.type(.title, .semibold)`: the dashboard's eight steps. On the Mac they are its sizes;
on a phone they are the system's text styles, so they grow with the size a person has chosen. Numbers
that change have digits of one width. Words for states come from `Words`, numbers from `Format`, both
from the list the server and the dashboard use (`Shared/words.json`, copied by `scripts/sync-words.sh`
of the main repository).

## Icons

The dashboard's, drawn as shapes: `Icon(.search)`. Using a new name is enough:
`scripts/sync-icons.py ../servera` finds it in the code and adds the drawing. System symbols are used
only where the system draws them itself (the share sheet).

## Add

One surface (`Pages/Add/AddSurface.swift`): a field, and under it a list that keeps its size from the
first question to the last. It stands in four places, on what its host gives it: `NewProjectPage`
(a pane; on a phone a sheet), `AddLayer` in a project (over the page like Search; on a phone a sheet),
`FirstApp` and `EmptyProject`.

- **What is typed is understood** as the dashboard understands it: `AddUnderstand`, `AddRun`,
  `AddFind`, `AddNames` and `AddSchedule` are its `web/src/features/add`, and `tools/add/check.sh ../servera`
  holds them to its test cases. The first row says what Return will do.
- **A step** (`AddStep`) is shown by one `AddView` and leads one step closer; Back returns to what was
  typed. `AddModel` moves, `AddViews` words, `AddCreate` makes and deploys and opens what it made.
- **What the workspace saved** (Save as Template… in a project's General) stands first in the templates,
  under Your Templates, and the list waits for it, so that Return never takes what stood first a moment
  before. Values it was saved without are asked for (`AskedValuesDialog`): a secret is not shown, also
  not when it has several lines, and an empty one is an answer too. An admin deletes it with a long press
  or a right click, or in People under Templates. An installation from before them answers 404: then there
  are none, and no Save as Template…. When they cannot be read for another reason, that and Try Again stand
  beside the other templates.
- **By keys** without leaving the field: arrows, ⌘ with an arrow, Page Up and Down, Return, Delete in
  an empty field and Escape go back.
- **What was begun stays** when a phone is folded or turned, or a window becomes narrow: the page and
  the sheet are two views of one `AddModel`, which the `Route` keeps until the place is left.
- **On a phone** the keyboard comes when the field is touched, or where something has to be written.
  A link on the pasteboard is offered with the system's paste button; the app reads nothing unasked.

**A folder** becomes the same things ([mac.md](mac.md)): by the row Folder, or dropped on a window of the
Mac. While it is dragged, ink in the colour of the main button gathers at the foot of the window and
round a project's card; one target holds it at a time. Then one dialog, the dashboard's: what it
becomes, what only the person knows, Deploy. Return deploys something new; a new version is pressed.

## The map

The project's services as cards on a grid of dots, in the same places as on the dashboard. Pressing a
card comes closer to it.

| | iPhone and iPad | Mac |
|---|---|---|
| Move the map | One finger | Scroll, or drag the ground |
| Zoom | Pinch; a double tap comes closer | Pinch, ⌘-scroll, a double click, the pill, ⌘+ and ⌘− |
| Open | Tap | Click, or Return on the card the keys are on |
| Its menu | Long press | Right-click |
| Move a card | Hold it, then drag | Drag it |
| Go from card to card | | Arrows by where they stand, Tab as they are read |

Two fingers on the map are the map's. The system closes a page that grew out of its card when they are
drawn together; over the map it waits for the map's own pinch, which takes them (`MapTouches`).

The eye (`MapEye`) and the cards (`MapCards`) are moved frame by frame, so a hand can take over at any
moment. Cards are laid out at the size they are seen and stretched only while the zoom changes: their
text is sharp at every zoom. From afar a card says less: first its last line goes, and
its name is blue where changes wait; then only the names are left, and at last only the icons.

A double click is one press: what comes under the pointer (the page a card grew into, the next change
in Review, a card under the pill that just left) does not take its second half (`Motion.doubleClick`).
One press also sends one request: the client takes the same change asked for again, while it is on its way
or within a double click, as the same press (`OnePress`), so no button has to see to that itself. What was sent is forgotten
after that time: it may hold a password.

A deploy is an amber light that travels round its card, drawn by Core Animation (`DeployRing`). When it
is live the ring closes once in green and a check is drawn; when it fails the card says why, in red.
What was held back before it went live (ADR 0105) is no failure: its light rests in amber, and every place that
names it, from the card to the notification, says "held back" in amber. Tables that are gone
are said in red before a deployment that failed: that harm is done, whatever became of it.
Where motion is reduced only the words change. Nothing is drawn while nothing is deployed.

## Coming closer

On a wide window a page grows out of the card that was pressed, and goes back into it (`Approach`). It
can be turned round at any moment. A page whose card is not in sight fades instead. On a phone it is
the system's own zoom, which the swipe back from the edge takes back by hand.

What a Compose file becomes is drawn with the same cards, lines, eye and keys before any of it exists
(`PlanMap`). Until there is a file, it is all the page asks for: its pane stands in the middle. Once the
file is read it moves aside, and the map stands beside it; a phone shows one of the two and a switch
between them. What is wrong with the file is said under it, in a sentence that leads to the line; when
the file is not to blame the sentence has **Try Again**. An import that fails says so over its button.

A move from Railway or Dokploy is one glass pill over the top left of the map that says how far it is. It
opens to its steps in place; on a phone they are a sheet. `Move` reads the steps as the dashboard's
`migration.ts` does, with the same tests: change both together. Railway's databases are copied from here,
with its token. For Dokploy's data a person runs a command on its server (`MoveCommandDialog`): it holds a
token that works once, so it is in the dialog and nowhere else, and the steps wait for what it sends. An
installation from before that copies nothing from Dokploy, and the last step says to do it by hand.

`SwitchDialog` switches a move over. One from Dokploy needs a command too when it copies: it takes the place
of the steps in the same dialog, and `MoveFollow` keeps one for each environment for as long as its switch
waits, so it can be shown again until then. A newer command is told by when it was made: the server lets one
last longer once it runs. Whether an installation switches from Dokploy is read from `GET /api/move/switch`
without a token: 410 where it does, 404 before (v0.1.0-rc.52 and older), for every role. Until that is known,
and where it does not, the domains stay with the person, as before.

## Changes

What was saved and not deployed is one pill at the foot, on the map and in a service: "2 changes",
**Review**, **Deploy** (⇧↵). On a phone it stands over the places. Review lists every change by
service: what runs now and what will, who made it, and a way to put it back. A service can be left out
of the deploy, and the deploy given a note. Where the same changes have just failed there is no Deploy
until one of them is edited: Review has it still.

While something is typed on the screen's keyboard, the pill waits behind it: over it, it would lie on the
field. A note stands above the pill, by the height the pill says it has.

There is one pill at a time. A page with changes of its own at the foot (rows of a table) says so with
`OwnFoot`, and the deploy waits until they are saved. Services that Sync copied and that never ran are a
pill too, "Not deployed yet": the server has no change to count for them.

## Bringing data back

A restore, a new database as it was at a moment and an import are asked for once, are answered at once, and
are then followed by the server's word (`Restoring`), as the dashboard does it: a connection that breaks, or a
phone that sleeps, changes nothing about them. A request whose answer was lost is never sent again, since that
would put the data back a second time over what was written meanwhile: the server is asked whether it began.

## Actions

What can be done to a service is written once (`ServiceAction`) and shown wherever the service is: its
page, its card's menu, the Mac's menu bar, Search. Only what the person may do is offered. An action
answers where it was pressed; what cannot be taken back asks first and says what is lost and what stays.
On a phone an action that changes what is online asks for Face ID, if the person wants it to.

## Confirming who it is

What changes how an installation runs or how someone signs in asks for the owner (ADR 0079 in the main
repository), and that holds for ten minutes on the device. There is one way to ask, `Proof`: the request is
sent, the installation answers `confirm_identity`, **Confirm It Is You** opens, and the request goes again.
`IdentityGate` is the same question in the place of a dialog's content.

- **A passkey confirms** where the account has one that works here (`confirmsWithPasskey`, ADR 0130). It
  belongs to the dashboard's address, which an app cannot name as its own, so the dashboard's page asks for it in
  the system's web sheet and hands back a code that only this app can use (`PasskeyConfirmation`). **Use
  Password Instead** is always there. Closing the sheet changes nothing.
- **A dialog that sends the password along** (`OwnerFields`) has no field then: its own button goes on.
- **Changing the password or the email address, adding a passkey and turning two-step sign-in off** keep asking for
  the password: these are the ways into the account.
- **Where the sheet cannot open the dashboard**, and with a server from before this, it is the password.
- **A question that is open** keeps the way it began with, also when the person is read again under it, and turns to the
  password when the server has no passkey for it any more.

## Who is signed in

`Session` is what `GET /me` says: who it is, what they may do, whether a passkey confirms. An administrator's also asks
which pages the server knows. Every screen reads it from there. It is read at the start, after what changes it, when the
server refuses what it allowed, and again for what changes elsewhere (`Session.loadAgain`): another administrator gives
or takes the role, a browser adds or removes a passkey, an update brings pages. That is when the app comes back to the
front, when a connection comes back after a minute, and when somebody without the role opens **Administrators**. Of two
readings at once the later one counts.

## Lost tables

A Postgres database whose tables disappeared (ADR 0107) says so in one line under its state: what went and
when, what else ran then, and the one thing to do next. `LossWords` has every state of it, as the
dashboard's `losses.ts` does. **Open Them Again** makes a copy beside the database; **Bring Them Back…**
says what would happen first, read from both databases, and on a phone asks for Face ID. The copy's page
has the same way back, over who uses which of the two; once the tables are back it only offers its own end,
since using it then would lose what was written since. A row says when it cannot be read whether tables are
missing, and until it is known a copy's page offers nothing. The server does the work: the line is as far as it is
when the app is opened again, and says once how it ended while it is watched. What it says of who may do
what, and why something cannot be done, is the server's answer. An installation from before it looked
shows none of it.

## Moving Servera

Servera itself moves to another server from that server's page (ADR 0115 in the main repository), and a server
is emptied from its own. The words and the steps are the dashboard's (`web/src/features/nodes`): `HomeSteps.swift`
decides them without a view, as `home.ts` does, `HomeMove.swift` and `Emptying.swift` show them.

- **Move Servera Here…** checks first. What stands in the way is a list with **Check Again**, or **Delete Old
  Copy** where that is all; otherwise the same dialog asks who it is, and says where an installation
  nobody could reach opens to everyone. The address of a server opens it with
  `#move-servera`, which is how the dialog a server joined with leads to it.
- **Three steps stand on both servers' pages.** In the middle one nobody answers, or a 503 that says so. That is
  part of it: the last known steps stay, `GET /system/home` is asked every two seconds, and only the bar says
  "Cannot check". An iPhone that has no network itself is not Servera being away.
- **Afterwards** the old home lists the names that still lead to it and Servera's copy, and the new one says
  while visitors still come in through the old one. An emptied server lists its names too, and offers **Remove**
  once none is left, all could be looked up and visitors do not come in through it (`ServerNode.canGo`). Remove
  itself says which names would stop working, and which could not be checked.
- **How the installation is reached changes with its home**: `GET /me` is asked again then (`SystemHome.reach`),
  and as a dialog opens that depends on it.
- **Move Services…** moves everything with its data to one server and says what stayed and why. A server that is
  offline can only have services without data deployed elsewhere.
- **Add Server** asks an installation without an address of its own for the server's, since it dials out. While
  it runs on somebody's computer that is all it asks: nothing behind a router could find it (`DialsOut`). A name
  that is taken is a 409 and stands under the name; what is wrong with the address is a 422 and stands under that.

An installation from before answers 404 to `GET /system/home`: none of this shows, Move Services deploys what
keeps no data elsewhere, and a private installation takes no servers, as before. No version number is read for it.

## Build servers

A server can build for the others and take no new services (ADR 0120 in the main repository). The words are the
dashboard's; `ServerNode` decides them without a view.

- **One item in a server's menu** (`ServerNode.uses`): **Use as Build Server** where the server says it can be one
  and there are others, and **Stop Using as Build Server** on one that is, in place of taking new services. That
  asks first only where services could not be deployed afterwards, and names them, or while it is not known
  whether there are any; **Remove** names them too.
- **Its page** lists what it is building, each leading to its deployment. In the list it stands among the ordinary
  servers under "Build server", amber only when no other server runs what it builds.
- **Build on a build server** is one of a service's Advanced rows, and in Search, once there is a build server or
  while it is on.
- **An installation without build servers** sends none of this, and nothing of it is shown.

## Administrators

Settings → People → **Administrators** (ADR 0128 in the main repository) is there for administrators, once the server
knows it (`Session.knowsAdministrators`). To add or remove one asks who it is (`Proof`). Whoever removes themselves is
led back to People, and what is an administrator's goes with the role, also when somebody else takes it. The
notification *Administrators changed* opens the page: it says no place of its own, so `PushPayload.link` does.

## Extensions

An extension (ADR 0129 in the main repository) says what its page holds as data; the page is ours, drawn from the
parts above. Settings has **Extensions** for administrators, once the server knows them (`Session.knowsExtensions`).
Installing, updating and removing stay in the dashboard, and a row leads there.

- **Whose page it is, is said by us.** On its first page and in every question of its buttons (`StandingLine`): the
  blue seal and "Reviewed by Servera", or an amber sign and "Not reviewed". A tap says what that means, on a Mac and
  with a pointer so does resting on it. Where that line does not stand, in the list and on the pages under the first,
  one that nobody read has the small amber sign beside its name.
- **A question of a row's button names the row** (`DialogFrame(about:)`), also when the row goes while it stands open:
  "Remove" alone would not say what.
- **Reading** (`ExtUI` in `ExtensionModels.swift`): block by block and row by row (`Each`), kinds and tones as plain
  text, so what this version cannot read costs that part and not the page. A kind it does not know says "This needs a
  newer version of the app". A button that lost one of its fields is left out: it would ask for less than it needs.
- **A press** (`ExtensionPressing`, `ExtensionScreen`) has a key and is sent once. While nobody answered, pressing again
  with the same answers keeps the key, so nothing is done twice. After a while it says "Still working on it". What came of
  it is said where it was pressed: in the question, under the row, under the heading. What was read in a question is not
  said again on the page. Whoever has gone on to another page hears of a failure there, in a toast with the extension's
  name, and is not taken away from it.
- **An extension that does not answer** keeps its last page, with "Last heard from …" over it and its buttons off. One
  that has sent no page yet, or is being removed, shows how it is in place of a page; a page that was taken away says
  so and leads back.
- **Ways out**: a link opens the browser and carries the arrow that says so; a service or deployment opens in the app.
- **Back** goes to the page someone came from. A page opened by its address, `/settings/extensions/<id>/<page>`, goes
  back to the one it is under, on a phone too: once the page is read, the one it names is put beneath it
  (`Place.lies`), and the arrow and the swipe both lead there.

`ExtensionTests` reads the server's own pages (`ServeraTests/ExtensionPages/`, copies of `internal/extui/testdata/pages`
there) and writes each as text from the parts it is drawn from; it has to equal the server's outline.
`ExtensionUITests` walks the demo's extension and presses its buttons: the demo refuses each, and says so where it was
pressed.

## A question of an agent

An agent that asks first (ADR 0108 in the main repository) waits on `/approve/<id>`, one page with the
dashboard's words (`Servera/Pages/Approve/`): what it wants, what is known about it, and **Don’t Allow**
beside **Allow Once** or **Allow for an Hour**. Both weigh the same. To allow asks for the owner, as a stop
does. The row in the list behind the state, a notification and a link all lead there.

It is asked over the place someone is at, and leads back there (`Route.follow`). **Not Now** under the two
answers leaves it unanswered in the list, as Escape does; after the last answer the button is **Done**. These are
the only ways back: over a question the bar is empty. With
something in hand it opens over that and leaves it as it was: a sheet on an iPhone and iPad
(`ApproveSheet`), a window of its own on a Mac. The way back from the question closes that window; Settings
or a link opened in it stays in it.

## While the app is closed

Widgets, Live Activities, notifications and the Mac's menu bar say the same words as the bar: "All
fine", "2 need you", "api is down", "api is deploying", "api is live". Trouble comes first and names
the thing, not its project; each line opens the place where it is mended. A deploy is a ring round the
mark: amber while it works, closed and green with a check when it is live, red where it failed, amber still where it was held back. Where
the system takes the colours away (the Lock Screen, tinted and clear Home Screens) the same picture
holds by shape alone: a check, a number, a full dot or an open one.

A question's notification says who asks and for what, as the server wrote it, and leads to its page. It
goes away once the question no longer waits, wherever it was answered. The list of what needs someone is a
moment behind, so the question itself is asked for before its notification is taken away.

## Search

⌘K on the Mac, the magnifier in the bar on both. It finds what has a name, every place and every
setting by the words people use, and does what the open page offers. Its index, words and order are the
dashboard's (`web/src/features/search`), kept free of views in `Servera/Pages/Search/`. After a change
there, change them here and run `tools/search/check.sh`: it tries them with the cases of the dashboard's
tests, without building the app.

## The entrance

The first minute is one picture: a field of dots with a round hollow in it. The hollow holds what is
asked, fills while a Mac downloads and starts Linux and Servera, casts the mark, and stays open for
the first folder. `Servera/Pages/Entrance/EntranceField.metal` draws it from one `EntrancePicture` a
frame; `MacStage` and `PhoneStage` say how the picture moves, and every word over it is SwiftUI.

What moves follows what happened: the hollow fills with the bytes that arrived, and a step is ticked
when it is done. The canvas stops while it is covered, and draws only on a change when nothing moves.
With Reduce Motion each state is a still picture and one dissolves into the next.

Connect Another is the same entrance: a dialog on the Mac, a page on the iPhone and iPad. The field ends
where words begin, so that no dot stands behind them.

## What only one of them has

**Mac**: several windows; the menu bar and its keys; a folder dropped on a window; the item in the menu
bar; being a server itself ([mac.md](mac.md)).

**iPhone and iPad**: widgets, Live Activities, notifications with a deploy's progress, pairing by
camera, haptics.

## Looking at it

A development build opens any page without a person:

| Argument | Does |
|---|---|
| `-demo YES` | Opens the demo ([demo.md](demo.md)) |
| `-server http://127.0.0.1:8080 -token srv_…` | Opens that installation for this launch, without pairing |
| `-at "/projects/storefront?service=api&tab=logs"` | Opens a place by the dashboard's address; names work too |
| `-at "/servers/<id>#move-servera"` | A server's page with the question whether Servera moves there |
| `-show search`, `add`, `state`, `shortcuts`, `deleted`, `connect`, `new-workspace` or `sign-out` | Opens that |
| `-show save-template` | On `-at "/projects/storefront/settings/general"`: Save as Template |
| `-show templates` | On `-at "/settings/people"`: the workspace's saved templates |
| `-show moving`, `-show move-switch`, `-show move-command` | On a project that is being moved: its steps, and over them its switch or the command for Dokploy's server |
| `-addStep template`, `-addText "shop"`, `-addEnter YES` | In Add: opens on a step, has that typed, presses Return on the first row |
| `-cookie "needs=many"` | Sent with every request, for a server of made-up data |
| `-folder '{"shop":{"index.html":"<h1>Hello</h1>"}}'` | Puts that folder online, as if it had been dropped where `-at` stands |
| `-look dark` | iPhone: the dark appearance |
| `-macAppearance dark`, `-macSize 1440x900` | Mac: the appearance, the window's size |
| `-show camera`, `camera-off` or `no-link` | iPhone, not paired: the page of the camera, and what its welcome says |
| `-pairLink "servera://pair?…"` | iPhone: asks whether to connect to that installation; the Mac takes it as `-openLink` |
| `-macSetup "download,60"` | Mac: holds the first run in a state (`MacFirstRun.swift` lists them); `play` goes through all |
| `-macSetupDrop static` or `node` | Mac: drops a small folder on the first run's `drop` |
| `-macSecond lastWay` or `unread` | Mac: this Mac is a server of the installation, and its Remove asks the second question; nothing is removed |
| `-macQuiet YES` | Mac: no Dock icon, and the window stays behind everything, for pictures |
| `-macDrive "wait:1;click:350,190;key:esc"` | Mac: presses and types by itself |
