"""Run only the reviewed, byte-pinned primitive Test262 slice in a native Zig VM."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent
MANIFEST = ROOT / "test262_manifest.json"

def locked(path, digest):
    local = (ROOT / path).resolve()
    if not local.is_relative_to(ROOT / "fixture/test262") or not local.is_file():
        raise ValueError("unapproved fixture path")
    data = local.read_bytes()
    if len(data) > 8192 or hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"pinned hash/size disagrees: {path}")
    return data

def invoke(binary, data):
    child = subprocess.run([binary], input=data, capture_output=True, timeout=2,
                           cwd=ROOT, env={"LANG": "C", "LC_ALL": "C"})
    if child.returncode != 0 or child.stderr or len(child.stdout) > 512:
        raise ValueError("invalid harness response")
    result = json.loads(child.stdout)
    if (set(result) != {"error_name", "assertions", "assertion_failed"}
            or not isinstance(result["assertion_failed"], bool)
            or type(result["assertions"]) is not int
            or not 0 <= result["assertions"] <= 2048
            or result["error_name"] is not None and not isinstance(result["error_name"], str)):
        raise ValueError("invalid harness schema")
    return result

def verify_harness(binary):
    controls = [
        (b"assert.sameValue(0, -0);", "HostRejected", 1, True),
        (b"assert.sameValue(0 / 0, 0 / 0);", None, 1, False),
        (b"assert.sameValue(1, '1');", "HostRejected", 1, True),
        (b"const x = x + 1;", "MissingBinding", 0, False),
    ]
    for source, error, count, failed in controls:
        actual = invoke(binary, source)
        if actual != {"error_name": error, "assertions": count, "assertion_failed": failed}:
            raise ValueError("harness control disagrees")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--harness", type=Path, default=ROOT/"zig-out/bin/zig-test262-subset")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    binary = str(args.harness.resolve())
    manifest = json.loads(MANIFEST.read_bytes())
    locked(manifest["license_file"], manifest["license_sha256"])
    # Authenticate all enrolled bytes before launching any test, not merely the first.
    reviewed = [(entry, locked(entry["local_file"], entry["sha256"])) for entry in manifest["cases"]]
    if not reviewed or len({e["upstream_path"] for e, _ in reviewed}) != len(reviewed):
        raise SystemExit("bad fixture manifest")
    verify_harness(binary)
    cases = []
    for row, source in reviewed:
        actual = invoke(binary, source)
        agreed = actual == {
            "error_name": row["error_name"], "assertions": row["assertions"], "assertion_failed": False,
        }
        cases.append({
            "upstream_path": row["upstream_path"],
            "topic": row["topic"],
            "status": row["expect_status"] if agreed else "fail",
            "sha256": row["sha256"],
            "result": actual,
        })
    report = {
        "suite": manifest["suite"], "revision": manifest["revision"],
        "scope": "curated upstream fixture bytes; one mode-neutral run per file using native primitive assertion host",
        "counts": dict(Counter(row["status"] for row in cases)), "cases": cases,
    }
    raw = json.dumps(report, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        args.output.write_text(raw, encoding="utf-8")
    else:
        print(raw, end="")
    return int(any(row["status"] == "fail" for row in cases))

if __name__ == "__main__":
    raise SystemExit(main())
