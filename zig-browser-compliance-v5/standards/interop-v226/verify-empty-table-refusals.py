"""Retain output boundaries for table variants outside the certified scope."""
import hashlib
import json
import subprocess
import sys
from pathlib import Path

wpt, renderer = (Path(arg) for arg in sys.argv[1:3])
rel = "css/CSS2/tables/height-width-table-001.xht"
raw = (wpt / rel).read_bytes()
def change(old, new):
    assert raw.count(old) == 1, old
    return raw.replace(old, new, 1)
cases = {
    "unedited": raw,
    "collapsed-border": change(b"border-collapse: separate", b"border-collapse: collapse"),
    "unresolved-percentage": change(b"width: 50px;", b"width: 50%;"),
    "border-box": change(b"border-collapse: separate;", b"border-collapse: separate; box-sizing: border-box;"),
    "rounded-border": change(b"border-collapse: separate;", b"border-collapse: separate; border-radius: 3px;"),
    "transparent-edge": change(b"border: green solid 25px;", b"border: rgba(0,128,0,0.5) solid 25px;"),
}
flags = ["snapshot", "--certify-static", "--standards-body-flow", "--static-xhtml", "--viewport", "800", "600"]
flags += ["--font-regular", "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
          "--font-bold", "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"]
sha = lambda data: hashlib.sha256(data).hexdigest()
results = []
for name, document in cases.items():
    run = subprocess.run([str(renderer), *flags], input=document, capture_output=True, timeout=30)
    if name == "unedited":
        assert run.returncode == 0 and run.stdout, (name, run.stderr)
    else:
        assert run.returncode != 0 and not run.stdout, (name, run.stderr)
    results.append({"name": name, "sha256": sha(document), "exit": run.returncode,
                    "bytes": len(run.stdout), "stderr": run.stderr.decode().strip()})
print(json.dumps({"original": rel, "renderer_sha256": sha(renderer.read_bytes()), "results": results},
                 sort_keys=True, indent=2))
