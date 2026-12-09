"""Package explicit Move 37 source and the verified Chromium evidence."""
import hashlib
import json
from pathlib import Path
import stat
import sys
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from package_v9 import verify_names

ROOT = Path(__file__).resolve().parent.parent
BASE = ROOT / "zig-browser-checkpoint-10.zip"
EXPECTED_BASE = "b59522d6695236952a9a6780d1d94ae843c70945dbb6a859b30a513d40b6d977"
DOC = "zig-browser-styled-runtime-v3/STABLE_V11.md"
SOURCE = (
    "zig-browser-css-intake/src/intake.zig",
    "zig-browser-styled-runtime-v3/build.zig",
    "zig-browser-styled-runtime-v3/src/main.zig",
    "zig-browser-styled-runtime-v3/src/stable_page.zig",
    "zig-browser-styled-runtime-v3/tests/loopback.py",
    "zig-browser-styled-runtime-v3/tests/stable_chromium.py",
    "zig-browser-styled-runtime-v3/tests/fixtures/stable_flow.html",
    "zig-browser-styled-runtime-v3/stable-chromium-v11.json",
    "zig-browser-compliance-v5/package_v11.py",
    DOC,
)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def build(output):
    if digest(BASE.read_bytes()) != EXPECTED_BASE:
        raise ValueError("Unexpected base snapshot")
    with ZipFile(BASE) as pack:
        verify_names(pack.namelist())
        manifest = json.loads(pack.read("CHECKPOINT.json"))
        members = {name: pack.read(name) for name in manifest["files"]}
        if set(pack.namelist()) != set(members) | {"CHECKPOINT.json"}:
            raise ValueError("Base contents changed")
        if any(digest(data) != manifest["files"][name] for name,data in members.items()):
            raise ValueError("Base content hash changed")
    for name in SOURCE:
        file = ROOT / name
        if file.is_symlink() or not file.is_file() or ROOT not in file.resolve().parents:
            raise ValueError(f"Unexpected source: {name}")
        members[name] = file.read_bytes()
    members["README.md"] = members[DOC]
    manifest = {"format":1,"checkpoint":11,"base_sha256":EXPECTED_BASE,
                "files":{k:digest(v) for k,v in sorted(members.items())},"evidence_index":DOC}
    members["CHECKPOINT.json"] = (json.dumps(manifest,indent=2)+"\n").encode()
    verify_names(list(members))
    with ZipFile(output,"w",compression=ZIP_DEFLATED,compresslevel=9) as pack:
        for name, data in sorted(members.items()):
            info = ZipInfo(name,(2026,12,8,0,0,0))
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | (0o755 if name.endswith(".sh") else 0o644)) << 16
            pack.writestr(info,data,compress_type=ZIP_DEFLATED,compresslevel=9)
    with ZipFile(output) as pack:
        if pack.testzip() is not None:
            raise ValueError("Corrupt archive")
    print(f"{len(members)} source and evidence files, {output.stat().st_size} bytes")

if __name__ == "__main__":
    build(Path(sys.argv[1]))
