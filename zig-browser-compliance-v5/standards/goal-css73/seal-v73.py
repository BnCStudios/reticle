"""Verify exact v72 original IDs and the fresh v73 receipt."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import sys
import subprocess
import tempfile

V72 = "f05275cc948b8d55517316de471f97f4ca27e88893730c52ea35c244bc3fa330"

def main():
    p = argparse.ArgumentParser(description=__doc__)
    fields = ("standards", "retention", "suite", "renderer", "layer-probe", "wpt", "wpt-source", "inventory")
    for name in (*fields, "prior-v72", "v67-sealer", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    a = p.parse_args()
    base = a.prior_v72.read_bytes()
    assert sha256(base).hexdigest() == V72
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
    proof["proof_sha256"]["v72-ledger"] = V72
    a.output.write_text(json.dumps(proof, indent=2) + "\n")

if __name__ == "__main__":
    main()
