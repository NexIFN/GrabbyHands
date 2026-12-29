"""Upload a zip to CurseForge.

Needs the CF_API_TOKEN secret and "## X-Curse-Project-ID: <id>" in the .toc.
If either is missing it says so and exits without failing, so the GitHub
release still goes out.
"""
import json, os, re, sys, urllib.request, uuid


version, zip_path, notes_path = sys.argv[1:4]
token = os.environ.get("CF_API_TOKEN", "").strip()
toc = open("GrabbyHands/GrabbyHands.toc", encoding="utf-8").read()
m = re.search(r"^## X-Curse-Project-ID:\s*(\d+)", toc, re.M)
if not token or not m:
    print("CurseForge skipped:", "no CF_API_TOKEN secret" if not token else "no X-Curse-Project-ID in the .toc")
    sys.exit(0)

metadata = {
    "changelog": open(notes_path, encoding="utf-8").read(),
    "changelogType": "markdown",
    "displayName": "Grabby Hands " + version,
    "gameVersions": [],
    "releaseType": "release",
}
boundary = uuid.uuid4().hex
body = b"".join([
    f"--{boundary}\r\nContent-Disposition: form-data; name=\"metadata\"\r\n\r\n".encode(),
    json.dumps(metadata).encode(), b"\r\n",
    f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"GrabbyHands.zip\"\r\n"
    "Content-Type: application/zip\r\n\r\n".encode(),
    open(zip_path, "rb").read(), b"\r\n",
    f"--{boundary}--\r\n".encode(),
])
UA = "GrabbyHands-release/1.0 (+https://github.com/NexIFN/GrabbyHands)"

def call(url, data=None, ctype=None):
    headers = {"X-Api-Token": token, "User-Agent": UA, "Accept": "application/json"}
    if ctype:
        headers["Content-Type"] = ctype
    req = urllib.request.Request(url, data=data, method="POST" if data else "GET", headers=headers)
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.status, r.read().decode(errors="replace")

# Find WoW Forever's game version on CurseForge (the client is 1.60.x).
def pick_version():
    _, vt = call("https://wow.curseforge.com/api/game/version-types")
    types = json.loads(vt)
    _, vs = call("https://wow.curseforge.com/api/game/versions")
    versions = json.loads(vs)
    tname = {t.get("id"): t.get("name") for t in types}
    print("Version types:", "; ".join(f'{t.get("id")}={t.get("name")}' for t in types))
    cands = [v for v in versions if "forever" in str(tname.get(v.get("gameVersionTypeID"), "")).lower()
             or "forever" in str(v.get("name", "")).lower()]
    if not cands:
        cands = [v for v in versions if str(v.get("name", "")).startswith("1.60")]
    for v in cands:
        print("Candidate:", v.get("id"), v.get("name"), "type", v.get("gameVersionTypeID"), tname.get(v.get("gameVersionTypeID")))
    if not cands:
        return None
    def key(v):
        return [int(x) if x.isdigit() else 0 for x in re.split(r"[.]", str(v.get("name", "0")))]
    return max(cands, key=key)

try:
    chosen = pick_version()
except urllib.error.HTTPError as e:
    print("Token check failed:", e.code, e.read().decode(errors="replace")[:300])
    sys.exit(1)
if not chosen:
    print("No WoW Forever game version found on CurseForge.")
    sys.exit(1)
print("Using game version", chosen.get("id"), chosen.get("name"))
metadata["gameVersions"] = [chosen.get("id")]
body = b"".join([
    f"--{boundary}\r\nContent-Disposition: form-data; name=\"metadata\"\r\n\r\n".encode(),
    json.dumps(metadata).encode(), b"\r\n",
    f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"GrabbyHands.zip\"\r\n"
    "Content-Type: application/zip\r\n\r\n".encode(),
    open(zip_path, "rb").read(), b"\r\n",
    f"--{boundary}--\r\n".encode(),
])

try:
    status, text = call(f"https://wow.curseforge.com/api/projects/{m.group(1)}/upload-file",
                        body, f"multipart/form-data; boundary={boundary}")
    print("CurseForge upload OK:", status, text)
except urllib.error.HTTPError as e:
    print("CurseForge upload failed:", e.code, e.read().decode(errors="replace")[:500])
    sys.exit(1)
