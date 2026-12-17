# Writes walk.env: what DemoWalkUITests opens, from ids.json and the pairing link the app was paired
# with (pairlink.txt). Usage: python3 walk.py && . ./walk.env && xcodebuild test … (docs/demo.md)
import json
from urllib.parse import urlparse, parse_qs
d = json.load(open("ids.json"))
P = ";".join(p["id"] + ":" + p["env"] for p in d["projects"].values())
S = ";".join(p["id"] + ":" + p["env"] + ":" + sid for p in d["projects"].values() for sid in p["services"].values())
I = parse_qs(urlparse(open("pairlink.txt").read().strip()).query)["id"][0]
open("walk.env", "w").write(f'export TEST_RUNNER_DEMO_WALK=1\nexport TEST_RUNNER_PROJECTS="{P}"\nexport TEST_RUNNER_SERVICES="{S}"\nexport TEST_RUNNER_INSTALLATION={I}\n')
