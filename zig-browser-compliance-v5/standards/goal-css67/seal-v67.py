"""Independently replay every pinned v66 pass and retain its exact ID set."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import tempfile
import sys

V66 = "b53811d293f64eca2e555668d953f6aeeea37fadfdf4c502d36830ca8aaeb4e4"

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("standards", "retention", "suite", "renderer", "layer-probe", "wpt", "wpt-source", "inventory", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    a = p.parse_args()
    v66 = a.standards / "goal-css66/release-css-progress.json"
    assert sha256(v66.read_bytes()).hexdigest() == V66
    previous = json.loads(v66.read_bytes())
    with tempfile.TemporaryDirectory() as t:
        intermediate = Path(t) / "retention.json"
        subprocess.run([sys.executable, str(a.standards / "goal-css66/seal-v66.py"),
                        "--base", str(a.standards / "goal-css65/release-css-progress.json"),
                        "--retention", str(a.retention), "--suite", str(a.suite),
                        "--renderer", str(a.renderer), "--layer-probe", str(a.layer_probe),
                        "--wpt", str(a.wpt), "--wpt-source", str(a.wpt_source), "--inventory", str(a.inventory),
                        "--output", str(intermediate)], check=True)
        proof = json.loads(intermediate.read_bytes())
    assert proof["denominator"] == previous["denominator"] == 40514
    assert proof["verified_urls"] == previous["verified_urls"]
    assert proof["verified"] == previous["verified"] == 2467
    assert proof["added_by_lane"] == previous["added_by_lane"] and proof["revision"] == previous["revision"]
    proof["retention_by_lane"]["cssom-author-layer"] = proof["added"]
    prior_count = proof["verified"]
    assert sum(proof["retention_by_lane"].values()) == prior_count
    proof.update(previous=prior_count, retention_replayed=prior_count, added=0, added_by_lane={})
    proof["proof_sha256"]["v66-ledger"] = V66
    a.output.write_text(json.dumps(proof, indent=2) + "\n")

if __name__ == "__main__":
    main()
