import json, os, sys, time, urllib.request, jwt

def call(path, body=None):
    token = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
                       os.environ["PRIVATE"], algorithm="ES256", headers={"kid": os.environ["KEY"]})
    r = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/" + path, headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"},
                               data=json.dumps(body).encode() if body else None)
    data = urllib.request.urlopen(r, timeout=30).read()
    return json.loads(data) if data else None

app = call("apps?filter[bundleId]=dev.pd494.moneta")["data"][0]["id"]

def builds():
    return call(f"builds?filter[app]={app}&sort=-uploadedDate&limit=10&include=buildBetaDetail")

if sys.argv[1] == "next":
    parts = max([int(n) for n in b["attributes"]["version"].split(".")] for b in builds()["data"])
    print(f"{parts[0]}.{(parts[1] if len(parts) > 1 else 0) + 1}")
else:
    want, given = sys.argv[2], False
    for _ in range(200):
        try:
            found = builds()
            states = {i["id"]: i["attributes"]["internalBuildState"] for i in found.get("included", [])}
            for b in found["data"]:
                if b["attributes"]["version"] != want: continue
                state = states.get(b["relationships"]["buildBetaDetail"]["data"]["id"])
                if b["attributes"]["processingState"] in ("FAILED", "INVALID"): sys.exit("Apple refused the build")
                if state == "IN_BETA_TESTING": print("on TestFlight"); sys.exit(0)
                if b["attributes"]["processingState"] == "VALID" and not given:
                    given = True
                    for g in call(f"apps/{app}/betaGroups")["data"]:
                        if g["attributes"]["isInternalGroup"] and not g["attributes"].get("hasAccessToAllBuilds"):
                            call(f"betaGroups/{g['id']}/relationships/builds", {"data": [{"type": "builds", "id": b["id"]}]})
        except OSError as e:
            print("retry", type(e).__name__, getattr(e, "code", ""), file=sys.stderr)
        time.sleep(4)
    sys.exit("Apple is still processing it")
