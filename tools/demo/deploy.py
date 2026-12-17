# Deploys every service of the demo's projects and gives the web ones a domain (after seed.py).
# Usage: SERVERA_URL=… SERVERA_TOKEN=… python3 deploy.py
import json, os, urllib.request
U = os.environ.get("SERVERA_URL", "http://servera.localhost"); T = os.environ["SERVERA_TOKEN"]
ids = json.load(open("ids.json"))
def api(m, p, b=None, q=""):
    req = urllib.request.Request(U + "/api/v1" + p + q, data=json.dumps(b).encode() if b is not None else None, method=m,
                                 headers={"Content-Type": "application/json", "Authorization": "Bearer " + T})
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read(); return r.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as e:
        return e.code, e.read()[:200].decode()
order = ["postgres", "redis", "api", "web", "worker", "ingest", "nightly-report", "site"]
for name, p in ids["projects"].items():
    for svc in sorted(p["services"], key=order.index):
        print(name, svc, api("POST", f"/services/{p['services'][svc]}/deployments", None, "?environment=" + p["env"])[0])
for proj, svc in [("storefront", "web"), ("storefront", "api"), ("analytics", "ingest"), ("docs", "site")]:
    p = ids["projects"][proj]
    print(svc, "domain", api("POST", f"/services/{p['services'][svc]}/domains", {}, "?environment=" + p["env"])[0])
