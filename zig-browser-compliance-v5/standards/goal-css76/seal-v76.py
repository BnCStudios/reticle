"""Verify exact v75 original IDs and the fresh v76 receipt."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import sys
import subprocess
import tempfile

V75 = "88a8f28a490776f898b97356f33fd37b8933ece65ee076a5eb732d11a73c4cd8"

def main():
    p = argparse.ArgumentParser(description=__doc__)
    fields = ("standards", "retention", "suite", "renderer", "layer-probe", "wpt", "wpt-source", "inventory")
    for name in (*fields, "prior-v75", "v67-sealer", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    a = p.parse_args()
    base = a.prior_v75.read_bytes()
    assert sha256(base).hexdigest() == V75
    previous = json.loads(base)
    with tempfile.TemporaryDirectory() as t:
        temp = Path(t) / "retention.json"
        args = [sys.executable, str(a.v67_sealer)]
        for name in fields:
            args.extend(("--" + name, str(getattr(a, name.replace("-", "_")))))
        subprocess.run(args + ["--output", str(temp)], check=True)
        proof = json.loads(temp.read_bytes())
    for key in ("revision", "denominator", "verified_urls", "verified", "retention_by_lane"):
        assert proof[key] == previous[key]
    assert proof["verified"] == proof["retention_replayed"] == 2467 and proof["added"] == 0
    proof["proof_sha256"]["v75-ledger"] = V75
    a.output.write_text(json.dumps(proof, indent=2) + "\n")

if __name__ == "__main__":
    main()
