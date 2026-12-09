"""Build the source-only parity checkpoint from the prior verified inventory."""
import hashlib
import json
import re
from pathlib import Path
import sys
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

import package_v9 as builder

ROOT = Path(__file__).resolve().parent.parent
builder.BASE = ROOT / "zig-browser-checkpoint-09.zip"
builder.SOURCE = {
    "zig-browser-html-oracle-v6": ("src/browser_tree.zig",),
    "zig-browser-css-intake": ("src/intake.zig",),
    "zig-browser-layout": ("layout.zig",),
    "zig-browser-style": ("src/cascade.zig",),
    "zig-browser-styled-runtime-v3": ("tests/loopback.py",),
    "zig-browser-js-core-v4": ("src/vm.zig",),
    "zig-browser-test-profile-v8": (
        "README.md", "build.zig", "profile.py", "ratchet.py", "test_ratchet.py",
        "parity-baseline-v9.json", "parity-baseline-v10.json", "profile-summary-v10.json",
    ),
    "zig-browser-compliance-v5": (
        "package_v10.py", "PARITY_V10.md", "verify_v10.py",
        "CSS_SIZING_V10.md", "chromium_css_sizing_v10.py",
        "chromium-css-sizing-v10.json", "chromium-css-geometry-v10.json",
        "js_limits.py", "js_limits_v10.json",
        "standards/README.md", "standards/TEST262_V10.md", "standards/test262_manifest.json",
        "standards/chromium_test262.py", "standards/chromium_test262_report.json",
        "standards/test262_report.json", "standards/test262_before_v10.json",
        "standards/test262_after_v10.json", "standards/chromium_test262_v10.json",
        "standards/chromium_radix_v10.py", "standards/chromium_radix_v10.json",
        "standards/wpt-tree-html-v10.json",
    ),
}

def build(path):
    # Use manifest, not a broad workspace search, to select upstream fixtures.
    suite = ROOT / "zig-browser-compliance-v5" / "standards"
    manifest = json.loads((suite / "test262_manifest.json").read_bytes())
    for case in manifest["cases"]:
        source = case["local_file"]
        if not re.fullmatch(r"fixture/test262/[A-Za-z0-9_.-]+[.]js", source):
            raise ValueError("Invalid pinned JS filename")
        if hashlib.sha256((suite / source).read_bytes()).hexdigest() != case["sha256"]:
            raise ValueError("Fixture hash mismatch")
        builder.SOURCE["zig-browser-compliance-v5"] += ("standards/" + source,)

    with ZipFile(builder.BASE) as base:
        builder.verify_names(base.namelist())
        previous = json.loads(base.read("CHECKPOINT.json"))
        members = {name: base.read(name) for name in previous["files"]}
        if (set(base.namelist()) != set(members) | {"CHECKPOINT.json"}
            or previous["checkpoint"] != 9
            or any(hashlib.sha256(data).hexdigest() != previous["files"][n] for n,data in members.items())):
            raise ValueError("Invalid base checkpoint")
    for directory, names in builder.SOURCE.items():
        for name in names:
            if not re.fullmatch(r"[A-Za-z0-9_./-]+", name):
                raise ValueError("Expected explicit source name")
            source = ROOT / directory / name
            if not source.is_file() or source.is_symlink() or ROOT not in source.resolve().parents:
                raise ValueError(f"Unavailable source: {source.name}")
            members[f"{directory}/{name}"] = source.read_bytes()

    evidence = "zig-browser-compliance-v5/PARITY_V10.md"
    members["README.md"] = members[evidence]
    manifest = {
        "format": 1, "checkpoint": 10,
        "base_sha256": hashlib.sha256(builder.BASE.read_bytes()).hexdigest(),
        "files": {n: hashlib.sha256(d).hexdigest() for n,d in sorted(members.items())},
        "evidence_index": evidence,
    }
    members["CHECKPOINT.json"] = (json.dumps(manifest,indent=2)+"\n").encode()
    builder.verify_names(list(members))
    with ZipFile(path,"w",compression=ZIP_DEFLATED,compresslevel=9) as pack:
        for name,data in sorted(members.items()):
            info = ZipInfo(name,(2026,12,8,0,0,0))
            info.create_system = 3
            info.external_attr = (0o100755 if name.endswith(".sh") else 0o100644) << 16
            pack.writestr(info,data,compress_type=ZIP_DEFLATED,compresslevel=9)
    with ZipFile(path) as pack:
        if pack.testzip() is not None:
            raise ValueError("Invalid ZIP")
    print(f"{len(members)} archive entries, {path.stat().st_size} bytes")

if __name__ == "__main__":
    build(Path(sys.argv[1]))
