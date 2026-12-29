"""Print the CHANGELOG.md section for one version."""
import re, sys
version = sys.argv[1]
text = open("CHANGELOG.md", encoding="utf-8").read()
m = re.search(r"^## " + re.escape(version) + r"\s*\n(.*?)(?=^## |\Z)", text, re.M | re.S)
print(m.group(1).strip() if m else "Grabby Hands " + version)
