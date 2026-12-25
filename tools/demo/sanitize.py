# Turns the recorder's answers into the app's demo.json: local names out, demo names in, no
# passwords, only the servers the demo shows (docs/demo.md).
# Usage: python3 sanitize.py fixtures.json ../../Servera/Demo/demo.json
import json, re, sys
src, dst = sys.argv[1], sys.argv[2]
f = json.load(open(src))
answers = f["answers"]

swaps = [
    ("demo@example.com", "alex@acme.example"),
    ("admin@example.com", "sam@acme.example"),
    (".servera.localhost", ".acme.example"),
    ("http://servera.localhost", "https://demo.servera.build"),
    ("servera.localhost", "demo.servera.build"),
    ("servera-test-mailpit", "smtp.acme.example"),
    ("servera@example.com", "alerts@acme.example"),
    ("192.168.65.1", "203.0.113.24"),
    ("172.21.0.6", "198.51.100.24"),
    ('"version":"dev"', '"version":"v0.1.0-rc.24"'),
    ('"version": "dev"', '"version": "v0.1.0-rc.24"'),
]
slug = re.compile(r"servera-servera-localhost-[a-z0-9]+")
# The recorder's own address (any host, port 8098), as the app was paired with it.
proxy_url = re.compile(r"https?://[0-9A-Za-z.-]+:8098")
proxy_host = re.compile(r"\b[0-9A-Za-z.-]+:8098")
secret = re.compile(r"(postgres(?:ql)?|redis|mysql|mongodb)://([^:/@\s\"]+):([^@\s\"]+)@")

# The servers: the online ones only, with names a reader would give them.
nodes = json.loads(answers.get("GET /api/v1/nodes?", {}).get("body") or "[]")
keep = [n for n in nodes if n.get("online")]
names = {}
for i, n in enumerate(keep):
    names[n["name"]] = ["fsn1-a", "fsn1-b", "hel1-a"][i] if i < 3 else n["name"]
gone = {n["id"] for n in nodes if not n.get("online")}

demo_projects = {p["id"] for p in json.load(open("ids.json"))["projects"].values()}
out = {}
for key, a in answers.items():
    if key.startswith("GET /api/v1/nodes/") and key.split("?")[0].endswith("/services") and a.get("body"):
        d = json.loads(a["body"])
        d["services"] = [x for x in d.get("services", []) if x.get("projectId") in demo_projects]
        d["volumes"] = [x for x in d.get("volumes", []) if x.get("projectId") in demo_projects]
        d["others"] = []
        a = dict(a, body=json.dumps(d))
    if any(g in key for g in gone):
        continue
    body = a.get("body")
    if body is not None:
        body = proxy_host.sub("demo.servera.build", proxy_url.sub("https://demo.servera.build", body))
        for old, new in swaps:
            body = body.replace(old, new)
        if key.startswith("GET /api/v1/github?"):
            # The development installation's GitHub App belongs to whoever set it up.
            body = re.sub(r'"(owner|account)":"[^"]*"', r'"\1":"acme"', body)
        body = secret.sub(lambda m: f"{m.group(1)}://{m.group(2)}:demo-password@", body)
        body = slug.sub("servera-acme", body)
        if key == "GET /api/v1/nodes?":
            fixed = []
            for n in keep:
                n = dict(n, name=names[n["name"]], version="v0.1.0-rc.24", address="198.51.100.24",
                         services=9, workloads=9, volumes=3)
                cap = dict(n.get("capacity") or {}, os="Ubuntu 24.04.2 LTS", arch="amd64", cpus=8, load1=0.42,
                           memoryBytes=16 << 30, diskBytes=320 << 30, diskFree=241 << 30)
                n["capacity"] = cap
                fixed.append(n)
            body = json.dumps(fixed, separators=(",", ":"))
        if key == "GET /api/v1/system/home?":
            # Where Servera runs, by the demo's name for it, and nothing of a move that was tried.
            d = json.loads(body)
            body = json.dumps({"nodeId": d["nodeId"], "name": names.get(d["name"], d["name"]), "copies": [], "former": [], "reachable": True,
                               "url": "https://demo.servera.build"}, separators=(",", ":"))
        if "/standby?" in key or key.startswith("GET /api/v1/system/upgrade?") or key == "GET /api/v1/settings/notifications?":
            d = json.loads(body)
            def prune(x):
                if isinstance(x, list):
                    return [prune(i) for i in x if not (isinstance(i, dict) and (i.get("nodeId") in gone or i.get("name") in ("node2", "node3")))]
                if isinstance(x, dict):
                    return {k: ([] if k == "activeAlerts" else prune(v)) for k, v in x.items()}
                return x
            body = json.dumps(prune(d), separators=(",", ":"))
        # The traffic asked nginx for pages it does not have: in the demo they are found.
        if "/logs" in key or "http" in key:
            body = body.replace('HTTP/1.1\\" 404 ', 'HTTP/1.1\\" 200 ').replace('"status":404', '"status":200')
            if body.startswith("{") or body.startswith("["):
                def drop(x):
                    if isinstance(x, list):
                        return [drop(i) for i in x if not (isinstance(i, dict) and "No such file" in json.dumps(i))]
                    if isinstance(x, dict):
                        y = {k: drop(v) for k, v in x.items()}
                        if "status4xx" in y and "status2xx" in y:
                            y["status2xx"] += y["status4xx"]
                            y["status4xx"] = 0
                        return y
                    return x
                body = json.dumps(drop(json.loads(body)), separators=(",", ":"))
            else:
                lines = []
                for line in body.split("\n"):
                    if line.startswith("data: ["):
                        items = [i for i in json.loads(line[6:]) if "No such file" not in json.dumps(i)]
                        line = "data: " + json.dumps(items, separators=(",", ":"))
                    lines.append(line)
                body = "\n".join(lines)
        for old, new in names.items():
            for sep in ('":"', '": "'):
                for field in ("name", "node", "nodeName"):
                    body = body.replace(f'"{field}{sep}{old}"', f'"{field}{sep}{new}"')
        a = dict(a, body=body)
    out[key] = a
# Asked only where a server is about to be removed, which the walk does not do: no name leads to one.
for n in keep:
    out.setdefault(f"GET /api/v1/nodes/{n['id'].upper()}/names?", {"status": 200, "contentType": "application/json", "body": '{"names":[],"unread":[]}'})
# Recorded before projects could be saved as templates: one that is saved, and what each project would be as one.
def said(key, what):
    out.setdefault(key, {"status": 200, "contentType": "application/json", "body": json.dumps(what, separators=(",", ":"))})
def value(places, suggested, text=None):
    v = {"places": [{"service": s, "key": k} for s, k in places], "secret": text is None, "suggested": suggested}
    return v if text is None else dict(v, value=text)
said("GET /api/v1/workspaces/01A2835F-8AB6-7120-A115-1B3C179D419F/templates?", [{
    "id": "01a2835f-b0c4-7a52-9d1e-3f6a8c2b7e10", "name": "Shop", "description": "A storefront with its API, worker and databases", "createdAt": "2026-12-20T14:05:00Z",
    "services": [{"name": "web", "kind": "app"}, {"name": "api", "kind": "app"}, {"name": "worker", "kind": "app"},
                 {"name": "postgres", "kind": "database", "template": "postgres"}, {"name": "redis", "kind": "database", "template": "redis"}],
    "asks": [{"id": "1", "key": "LICENSE_KEY", "secret": True, "for": []}, {"id": "2", "key": "SHOP_NAME", "secret": False, "for": ["api", "web"]}]}])
postgres = {"name": "postgres", "kind": "database", "template": "postgres"}
for project, environment, services, values in [
    ("01A2835F-8ABB-71AE-BA42-734F77C3E087", "01A2835F-8ABB-71C3-90EE-8FAC8151CD1E",
     [postgres, {"name": "redis", "kind": "database", "template": "redis"}] + [{"name": n, "kind": "app"} for n in ("api", "web", "worker")],
     [value([("", "LICENSE_KEY")], "ask"), value([("api", "LOG_LEVEL")], "keep", "info"),
      value([("postgres", "POSTGRES_PASSWORD")], "generate"), value([("redis", "REDIS_PASSWORD")], "generate"), value([("web", "API_URL")], "keep", "http://api.railway.internal")]),
    ("01A2835F-A3CA-72A7-8C8D-D417E367AE40", "01A2835F-A3CA-72BD-BE9F-250757EE5905",
     [postgres] + [{"name": n, "kind": "app"} for n in ("ingest", "nightly-report")], [value([("postgres", "POSTGRES_PASSWORD")], "generate")]),
    ("01A2835F-A44A-780D-ACFB-7E41BAE7568D", "01A2835F-A44A-7827-A20C-0A38C307EA7E", [{"name": "site", "kind": "app"}], []),
]:
    said(f"GET /api/v1/projects/{project}/template?environment={environment}", {"services": services, "values": values})
# Who administers the installation: the demo's user and somebody else, and one who could. Never whom the
# development installation has.
me = json.loads(out["GET /api/v1/me?"]["body"])["user"]
out.pop("GET /api/v1/settings/administrators?", None)
said("GET /api/v1/settings/administrators?", {
    "administrators": [{"userId": me["id"], "name": me["name"], "email": me["email"]},
                       {"userId": "01a2835f-b7d2-7c18-8e4a-5d0c9b3f6a21", "name": "Sam Rivera", "email": "sam@acme.example"}],
    "people": [{"userId": "01a2835f-b7e9-7f63-a2b5-1c8e4d7a9032", "name": "Robin Chen", "email": "robin@acme.example"}]})
for k in list(out):
    if "srv_" in json.dumps(out[k]) and "prefix" not in json.dumps(out[k]):
        print("token-like text in", k)
json.dump({"recordedAt": f["recordedAt"], "answers": out}, open(dst, "w"), separators=(",", ":"))
print(len(out), "answers;", sum(len(json.dumps(v)) for v in out.values()) // 1024, "KB; servers", list(names.values()))
