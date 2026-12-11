"""Early native compatibility check; never substitutes for the full replay."""
import argparse
import hashlib
import json
import resource
import subprocess
from pathlib import Path

def sha(data):
    return hashlib.sha256(data).hexdigest()

p = argparse.ArgumentParser()
p.add_argument("renderer", type=Path)
p.add_argument("wpt", type=Path)
p.add_argument("receipt", type=Path, help="Prior complete replay receipt")
args = p.parse_args()
prior = json.loads(args.receipt.read_text())
paths = (
    "css/CSS2/backgrounds/background-326-ref.xht",
    "css/CSS2/backgrounds/background-326.xht",
    "css/CSS2/backgrounds/background-root-001-ref.xht",
)
rows = []
for path in paths:
    result = subprocess.run(
        [str(args.renderer.resolve()), "snapshot", *prior["flags"], "--static-xhtml"],
        input=(args.wpt / path).read_bytes(), capture_output=True, timeout=15,
    )
    actual = [result.returncode, len(result.stdout), sha(result.stdout), sha(result.stderr)]
    rows.append({"path": path, "matched": actual == prior["results"][path], "actual": actual})
print(json.dumps({"renderer_sha256": sha(args.renderer.read_bytes()),
                  "inherited_stack_limits": resource.getrlimit(resource.RLIMIT_STACK),
                  "results": rows}, indent=2))
raise SystemExit(not all(row["matched"] for row in rows))
