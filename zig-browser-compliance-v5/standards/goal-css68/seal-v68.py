"""Verify exact v67 retained original IDs and the fresh v68 receipt."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import sys
import subprocess
import tempfile

V67 = "efeac5f1836268b91fa066ab5f0593ce836bb1fbc06ca823bf9bfcc06ce06123"

def main():
    p = argparse.ArgumentParser(description=__doc__)
    fields = ("standards", "retention", "suite", "renderer", "layer-probe", "wpt", "wpt-source", "inventory")
    for name in (*fields, "prior-v67", "v67-sealer", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    a = p.parse_args()
    base = a.prior_v67.read_bytes()
    assert sha256(base).hexdigest() == V67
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
    proof["proof_sha256"]["v67-ledger"] = V67
    a.output.write_text(json.dumps(proof, indent=2) + "\n")

if __name__ == "__main__":
    main()
