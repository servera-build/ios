# The demo

**Try the Demo** on the first screen opens an installation that is not there: Acme, with three
projects (storefront, analytics, docs), their deploys, logs, metrics, databases, variables,
servers and settings. It needs no account, no network and no server. App Review uses it, and so can
anyone who wants to look before installing Servera. **Leave Demo** in the account menu ends it; it
is never kept across launches and turns on no notifications; a widget shows it as it is, all fine.

## How it works

`Servera/Model/Demo.swift` registers a `URLProtocol` for `demo.servera.build`. Every request the
app makes to that address is answered from `Servera/Demo/demo.json`: answers recorded on a real
installation, keyed by method, path and query. No screen knows it is in the demo.

- The example extension, Errors, is written by hand in `demo-extensions.json`, in the same shape, with a time of its
  own. Recording again leaves it alone; the services and deployments its rows open must be in `demo.json`.
- Times in an answer move forward by how long ago it was recorded, so a deploy made "45 minutes
  ago" stays 45 minutes ago and a chart of the last day has its points.
- A query the recording did not see (another time range) gets that path's closest recorded answer,
  and a project's logs only the lines of the services and with the words asked for.
- `WalkTests.demoAnswersEverything` opens every page and fails with what the demo has no answer for.
- A live stream (logs) plays what was recorded and stays open, as a quiet one would.
- Who administers the installation is made up by `sanitize.py`: two people, and one who could be added.
- Anything that would change something (POST, PUT, PATCH, DELETE) answers 403 with "This is a
  demo: nothing in it changes." The screens show it as they show any refusal.
- The terminal has no container to reach: a small shell answers a few commands (`ls`, `ps`, `env`,
  …) and says what the real one does.

A development build opens the demo at launch with `-demo YES`.

## Recording it again

When the screens ask for something new, record the demo again on a development installation
(`make dev` in servera-build/servera) with the tools in `tools/demo/`:

1. Make a user for the demo on the development installation, an administrator, and a token for it;
   then `SERVERA_URL=http://servera.localhost SERVERA_TOKEN=srv_… python3 seed.py`, then
   `python3 deploy.py`. Let the services run, and send their web services some requests, for a
   while: the charts show what the last hours held.
2. Run the recorder in front of the installation: `go run ./recorder fixtures.json`. It listens on
   port 8098 and keeps every GET answer under `/api/v1`.
3. Pair a simulator with the installation through the recorder: make a pairing link as the demo's
   user and set its `url` to `http://<this Mac's address>:8098`. Save the link as `pairlink.txt`.
4. `python3 walk.py && . ./walk.env`, then run `DemoWalkUITests` on that simulator
   (`xcodebuild test … -only-testing:ServeraUITests/DemoWalkUITests`). It opens every project,
   service tab, server and settings pane from a fresh launch each.
5. `python3 sanitize.py fixtures.json ../../Servera/Demo/demo.json`: the recorder's address, local
   names and e-mail addresses become the demo's, passwords in connection strings become
   `demo-password`, only online servers stay, and a server shows only the demo's services. Where Servera
   runs is kept without any move of it, and no name leads to a server (`/nodes/<id>/names`, which the walk
   never asks for). The saved template, and what each project would be as one, are written there too.
6. Look for anything personal before committing: `grep -iE 'localhost|@example|<your names>'`
   on the file should find nothing.
