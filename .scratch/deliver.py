import json, os, runpy, sys, urllib.error, urllib.request
want = open(".scratch/deliver").read().strip()
sys.argv = ["asc.py", want]
call = runpy.run_path(".scratch/asc.py")["call"]
import jwt, time
def post(path, body):
    token = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
                       os.environ["PRIVATE"], algorithm="ES256", headers={"kid": os.environ["KEY"]})
    r = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/" + path, json.dumps(body).encode(),
                               {"Authorization": "Bearer " + token, "Content-Type": "application/json"})
    try:
        t = urllib.request.urlopen(r).read(); return json.loads(t) if t else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"{path} {e.code} {[(x['code'], x['title']) for x in json.loads(e.read())['errors']]}")
app = call("apps?filter[bundleId]=dev.pd494.moneta")["data"][0]["id"]
builds = call(f"builds?filter[app]={app}&filter[version]={want}")["data"]
if not builds or builds[0]["attributes"]["processingState"] != "VALID": sys.exit("the build is not ready")
users = call("users?limit=50")["data"]
if len(users) != 1: sys.exit("more than one person is on the team, so stop")
me = users[0]["attributes"]
groups = [g for g in call(f"betaGroups?filter[app]={app}")["data"] if g["attributes"]["isInternalGroup"]]
group = groups[0] if groups else post("betaGroups", {"data": {"type": "betaGroups", "attributes": {"name": "Me", "isInternalGroup": True, "hasAccessToAllBuilds": True},
    "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})["data"]
print("group ready")
if not call(f"betaGroups/{group['id']}/betaTesters")["data"]:
    post("betaTesters", {"data": {"type": "betaTesters", "attributes": {"email": me["username"], "firstName": me["firstName"], "lastName": me["lastName"]},
        "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group["id"]}]}}}})
print("testers", [(t["attributes"]["inviteType"], t["attributes"].get("state")) for t in call(f"betaGroups/{group['id']}/betaTesters")["data"]])
