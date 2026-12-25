import json, os, sys, time, urllib.request, jwt

def call(path):
    token = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
                       os.environ["PRIVATE"], algorithm="ES256", headers={"kid": os.environ["KEY"]})
    r = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/" + path, headers={"Authorization": "Bearer " + token})
    return json.load(urllib.request.urlopen(r))

app = call("apps?filter[bundleId]=dev.pd494.moneta")["data"]
print("apps found:", len(app))
app = app[0]["id"]
for g in call(f"apps/{app}/betaGroups")["data"]:
    a = g["attributes"]
    n = call(f"betaGroups/{g['id']}/betaTesters?limit=200")["data"]
    print("group internal:", a["isInternalGroup"], "all builds:", a.get("hasAccessToAllBuilds"), "testers:", len(n))
want = sys.argv[1] if len(sys.argv) > 1 else None
for _ in range(60):
    found = call(f"builds?filter[app]={app}&sort=-uploadedDate&limit=5&include=buildBetaDetail")
    states = {i["id"]: i["attributes"]["internalBuildState"] for i in found.get("included", [])}
    rows = [(b["attributes"]["version"], b["attributes"]["processingState"], states.get(b["relationships"]["buildBetaDetail"]["data"]["id"])) for b in found["data"]]
    print(rows, flush=True)
    mine = [r for r in rows if r[0] == want]
    if not want or (mine and mine[0][1] != "PROCESSING"): break
    time.sleep(30)
