#!/usr/bin/env python3
"""Bump the version and rebuild manifest.json from what's in the repo.
The Kindle downloads manifest.json and every file it lists."""
import json, os, re, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
vfile = os.path.join(root, "lifeops.koplugin/lifeops/version.lua")
cur = int(re.search(r"return (\d+)", open(vfile).read()).group(1))
new = cur + 1 if "--same" not in sys.argv else cur
open(vfile, "w").write("-- bumped by the release script; the Kindle compares this with manifest.json\nreturn %d\n" % new)
plugin = []
for d, _, files in os.walk(os.path.join(root, "lifeops.koplugin")):
    for f in sorted(files):
        if f.endswith(".lua"):
            plugin.append(os.path.relpath(os.path.join(d, f), os.path.join(root, "lifeops.koplugin")))
fonts = sorted(f for f in os.listdir(os.path.join(root, "fonts")) if f.endswith(".ttf"))
data = sorted(f for f in os.listdir(os.path.join(root, "data"))) if os.path.isdir(os.path.join(root, "data")) else []
notes = os.environ.get("NOTES") or None
json.dump({"version": new, "notes": notes, "plugin": sorted(plugin), "fonts": fonts, "data": data},
          open(os.path.join(root, "manifest.json"), "w"), indent=1)
print("version", new, "files", len(plugin), "fonts", len(fonts))
