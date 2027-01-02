# list, or: off <workflow name>, or: on <workflow name>
import json, os, sys, time, urllib.request, urllib.error, jwt

def call(path, body=None, method="GET"):
    token = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
                       os.environ["PRIVATE"], algorithm="ES256", headers={"kid": os.environ["KEY"]})
    r = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/" + path, method=method,
                               headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"}, data=json.dumps(body).encode() if body else None)
    try:
        return json.load(urllib.request.urlopen(r, timeout=30))
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path.split('/')[0]}: {e.code} " + "; ".join(x.get("code", "") + " " + x.get("title", "") for x in json.load(e).get("errors", [])))

action, _, name = sys.argv[1].partition(" ")
for product in call("ciProducts")["data"]:
    for w in call(f"ciProducts/{product['id']}/workflows?limit=50")["data"]:
        a = w["attributes"]
        if action in ("on", "off") and a["name"] == name:
            a = call(f"ciWorkflows/{w['id']}", {"data": {"type": "ciWorkflows", "id": w["id"], "attributes": {"isEnabled": action == "on"}}}, "PATCH")["data"]["attributes"]
            print("changed:")
        print(product["attributes"]["name"], "|", a["name"], "| enabled", a["isEnabled"], "|", [k for k, v in a.items() if k.endswith("StartCondition") and v])
