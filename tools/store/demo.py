# The demo as the store's pictures show it: written over the recorded one inside the app that is
# installed on a simulator, so the app that ships keeps its own. Nothing here is a screen: every page
# draws what it would draw on an installation that is so.
# Usage: demo.py <simulator id> tall|wide [down]
#   tall, wide: the storefront's cards, placed for an upright or a sideways screen
#   down: its api ran out of memory two minutes ago
import json, os, subprocess, sys
from datetime import datetime, timedelta

device, shape = sys.argv[1], sys.argv[2]
down = "down" in sys.argv[3:]
here = os.path.dirname(os.path.abspath(__file__))
source = os.path.join(here, "../../Servera/Demo/demo.json")
app = subprocess.run(["xcrun", "simctl", "get_app_container", device, "build.servera.app", "app"],
                     check=True, capture_output=True, text=True).stdout.strip()

text = open(source).read()
# Addresses a shop would have, and that fit on a card; a request that fits on one line of a phone.
for long, short in (("web-storefront.acme.example", "shop.acme.example"), ("api-storefront.acme.example", "api.acme.example"),
                    ("?size=large&utm_source=newsletter", ""), ("?size=large\\u0026utm_source=newsletter", ""),
                    ("/products/walnut-board", "/products/tray"), ("/products/linen-apron", "/products/apron"), ("/products/ceramic-mug", "/products/mug")):
    text = text.replace(long, short)
demo = json.loads(text)
answers = demo["answers"]

PLACES = {
    "tall": {"web": (150, 0), "api": (0, 320), "worker": (300, 320), "postgres": (0, 640), "redis": (300, 640)},
    "wide": {"web": (0, 240), "api": (400, 240), "worker": (400, 540), "postgres": (800, 100), "redis": (800, 400)},
}[shape]


def stamp(minutes):
    at = datetime.fromisoformat(demo["recordedAt"].replace("Z", "+00:00")) - timedelta(minutes=minutes)
    return at.strftime("%Y-%m-%dT%H:%M:%S.000Z")


for key, answer in answers.items():
    if "/projects/" in key and "/canvas?" in key:
        canvas = json.loads(answer["body"])
        ids = {one["service"]["name"]: one["service"]["id"] for one in canvas["services"]}
        if "worker" not in ids:
            continue
        for one in canvas["services"]:
            service = one["service"]
            service["canvasX"], service["canvasY"] = PLACES[service["name"]]
            if down and service["name"] == "api":
                one["state"] = {"is": "down"}
                one["deployment"] |= {"status": "crashed", "statusDetail": "out of memory", "finishedAt": stamp(2), "updatedAt": stamp(2)}
                one["replicas"] = [one["replicas"][0] | {"state": "exited", "oomKilled": True}]
        # The worker takes its orders from the queue in redis.
        canvas["connections"].append({"from": ids["worker"], "to": ids["redis"], "keys": ["REDIS_URL"]})
        project = canvas["services"][0]["service"]["projectId"]
        answer["body"] = json.dumps(canvas)
        if down:
            needs = json.loads(answers["GET /api/v1/needs?"]["body"])
            needs |= {"state": "needs", "count": 1, "rows": [{
                "id": f"down:{ids['api']}", "rank": "broken", "title": "api is down", "detail": "It ran out of memory",
                "where": "storefront", "projectId": project, "snoozable": False, "since": stamp(2), "action": {"label": "Open", "url": f"/projects/{project}?service={ids['api']}", "place": "service"}}]}
            answers["GET /api/v1/needs?"]["body"] = json.dumps(needs)

# Clocks agree: a line that carries a time of its own would tell another one than the status bar.
for key, answer in answers.items():
    if "/projects/" in key and "/logs?" in key:
        page = json.loads(answer["body"])
        page["entries"] = [e for e in page["entries"] if not e["message"].startswith("20")]
        for entry in page["entries"]:
            (entry.get("attributes") or {}).pop("time", None)
        answer["body"] = json.dumps(page)

with open(os.path.join(app, "demo.json"), "w") as out:
    json.dump(demo, out)
print(shape, "down" if down else "fine", "in", device)
