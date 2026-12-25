import runpy, sys, os, json, urllib.error
sys.argv = ["asc.py"]
call = runpy.run_path(".scratch/asc.py")["call"]
def show(name, path, pick):
    try: print(name, [pick(x) for x in call(path)["data"]], flush=True)
    except urllib.error.HTTPError as e: print(name, e.code, json.loads(e.read())["errors"][0]["title"])
app = call("apps?filter[bundleId]=dev.pd494.moneta")["data"][0]["id"]
show("users", "users?limit=50", lambda u: u["attributes"]["roles"])
show("groups", f"betaGroups?filter[app]={app}", lambda g: (g["attributes"]["isInternalGroup"], g["attributes"].get("hasAccessToAllBuilds")))
show("testers", f"betaTesters?filter[apps]={app}", lambda t: (t["attributes"]["inviteType"], t["attributes"].get("state")))
