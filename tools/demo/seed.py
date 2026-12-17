# Seeds the demo's workspace (Acme: storefront, analytics, docs) on a development installation, as
# the demo's user; writes ids.json for walk.py and sanitize.py. See docs/demo.md.
# Usage: SERVERA_URL=http://servera.localhost SERVERA_TOKEN=srv_… python3 seed.py
import json, os, sys, urllib.request
U = os.environ.get("SERVERA_URL", "http://servera.localhost")
TOKEN = os.environ["SERVERA_TOKEN"]
op = urllib.request.build_opener()

def api(method, path, body=None, q=""):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(U + "/api/v1" + path + q, data=data, method=method,
                                 headers={"Content-Type": "application/json", "Authorization": "Bearer " + TOKEN})
    try:
        with op.open(req) as r:
            raw = r.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        print("ERR", method, path, e.code, e.read()[:300].decode(), file=sys.stderr)
        raise

me = api("GET", "/me")
found = [w for w in me["workspaces"] if w["name"] == "Acme"]
wsid = found[0]["id"] if found else api("POST", "/workspaces", {"name": "Acme"})["id"]
existing = {p["name"]: p for p in api("GET", "/projects") if p.get("workspaceId") == wsid}
out = {"workspace": wsid, "projects": {}}

def project(name, desc):
    if name in existing:
        pid = existing[name]["id"]
        env = existing[name]["environments"][0]["id"]
    else:
        p = api("POST", "/projects", {"name": name, "description": desc, "workspaceId": wsid})
        pid, env = p["project"]["id"], p["environment"]["id"]
    out["projects"][name] = {"id": pid, "env": env, "services": {}}
    return pid, env

def service(pid, env, name, x, y, **kw):
    body = {"name": name, "canvasX": x, "canvasY": y, "deploy": False}
    body.update({k: v for k, v in kw.items() if k in ("source", "template", "version", "variables", "starter")})
    s = api("POST", f"/projects/{pid}/services", body, f"?environment={env}")
    sid = s["id"] if "id" in s else s["service"]["id"]
    q = f"?environment={env}"
    if "deploy" in kw:
        cfg = api("GET", f"/services/{sid}/config", q=q)
        cfg.setdefault("deploy", {}).update(kw["deploy"])
        api("PUT", f"/services/{sid}/config", cfg, q)
    out["projects"][[k for k, v in out["projects"].items() if v["id"] == pid][0]]["services"][name] = sid
    return sid

# Cards are 292 wide: neighbours sit 340 apart (48 between), rows 230 apart, as on the
# dashboard's grid (web/src/features/project/canvasLayout.ts).
loop = lambda line: "sh -c 'i=0; while true; do i=$((i+1)); " + line + "; sleep 3; done'"

pid, env = project("storefront", "The shop: web, API and the order worker")
service(pid, env, "postgres", 0, 460, template="postgres", version="17")
service(pid, env, "redis", 340, 460, template="redis")
service(pid, env, "api", 170, 230, source={"type": "image", "image": "traefik/whoami:v1.10"},
        variables={"DATABASE_URL": "${{postgres.DATABASE_URL}}", "REDIS_URL": "${{redis.REDIS_URL}}", "LOG_LEVEL": "info"})
service(pid, env, "web", 170, 0, source={"type": "image", "image": "nginx:1.27-alpine"},
        variables={"API_URL": "http://api.railway.internal"})
service(pid, env, "worker", 510, 230, source={"type": "image", "image": "busybox:1.36"},
        deploy={"startCommand": loop('echo "order #$((10400+i)) packed and labelled in $((RANDOM%80+20))ms"')})

pid, env = project("analytics", "Events in, a report every night")
service(pid, env, "postgres", 0, 230, template="postgres", version="17")
service(pid, env, "ingest", 170, 0, source={"type": "code", "runtime": "bun"}, starter="http")
service(pid, env, "nightly-report", 340, 230, source={"type": "image", "image": "busybox:1.36"},
        deploy={"cronSchedule": "0 3 * * *", "startCommand": "sh -c 'echo report: 18,204 events, 1,312 sessions, 3.1% conversion'"})

pid, env = project("docs", "The public documentation site")
service(pid, env, "site", 230, 120, source={"type": "image", "image": "nginx:1.27-alpine"})

json.dump(out, open("ids.json", "w"), indent=1)
print(json.dumps(out, indent=1))
