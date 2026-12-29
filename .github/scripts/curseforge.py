"""Upload a zip to CurseForge.

Needs the CF_API_TOKEN secret and "## X-Curse-Project-ID: <id>" in the .toc.
If either is missing it says so and exits without failing, so the GitHub
release still goes out.
"""
import json, os, re, sys, urllib.request, uuid

GAME_VERSION_FOREVER = 88568  # CurseForge's "WoW: Forever" game version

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
    "gameVersions": [GAME_VERSION_FOREVER],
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
req = urllib.request.Request(
    f"https://wow.curseforge.com/api/projects/{m.group(1)}/upload-file",
    data=body, method="POST",
    headers={"X-Api-Token": token, "Content-Type": f"multipart/form-data; boundary={boundary}"},
)
try:
    with urllib.request.urlopen(req, timeout=120) as r:
        print("CurseForge upload OK:", r.read().decode())
except urllib.error.HTTPError as e:
    print("CurseForge upload failed:", e.code, e.read().decode())
    sys.exit(1)
