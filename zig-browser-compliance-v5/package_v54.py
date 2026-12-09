"""Build the private upstream fixes kit using an explicit file allowlist."""
import hashlib
import json
from pathlib import Path
import stat
import sys
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from package_v9 import verify_names

ROOT = Path(__file__).resolve().parent.parent
BASE = ROOT / "zig-browser-checkpoint-53-expanded.zip"
PIN = "9f70c8d9bee44ad52f3d6fb6c4b7aad5833b59a0776ab2a2dff738196e1a231c"
DOC = "zig-browser-test-profile-v8/CHECKPOINT_V54.md"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def build(destination, include):
    if sha(BASE.read_bytes()) != PIN:
        raise ValueError("Incorrect v53 expanded base")
    with ZipFile(BASE) as base:
        verify_names(base.namelist())
        prior = json.loads(base.read("CHECKPOINT.json"))
        entries = {p:base.read(p) for p in prior["files"]}
        if set(base.namelist()) != set(entries) | {"CHECKPOINT.json"}:
            raise ValueError("Base inventory differs")
        if any(sha(b) != prior["files"][p] for p,b in entries.items()):
            raise ValueError("Base hash differs")
    additions = dict.fromkeys(("zig-browser-compliance-v5/package_v54.py", DOC))
    for item in include:
        dest, sep, src = item.partition(":=")
        if dest in additions:
            raise ValueError(f"Repeated archive path: {dest}")
        additions[dest] = src if sep else dest
    verify_names(list(additions))
    for p, src in additions.items():
        source = Path(src or p)
        if source.is_absolute() or ".." in source.parts or any(x.startswith(".") for x in source.parts):
            raise ValueError(f"Unexpected source location for {p}")
        file = ROOT / source
        if file.is_symlink() or not file.is_file() or ROOT not in file.resolve().parents:
            raise ValueError(f"Unexpected source file: {p}")
        entries[p] = file.read_bytes()
    entries["README.md"] = entries[DOC].replace(b"](../zig-browser-", b"](zig-browser-")
    meta = {"format":1,"checkpoint":54,"base_sha256":PIN,
            "files":{p:sha(b) for p,b in sorted(entries.items())},"evidence_index":DOC}
    entries["CHECKPOINT.json"] = (json.dumps(meta,indent=2)+"\n").encode()
    verify_names(list(entries))
    with ZipFile(destination,"w",compression=ZIP_DEFLATED,compresslevel=9) as z:
        for p,b in sorted(entries.items()):
            if b"-----BEGIN " + b"PRIVATE KEY-----" in b:
                raise ValueError(f"Unexpected private-key marker in {p}")
            info=ZipInfo(p,(2026,12,8,0,0,0))
            info.create_system=3
            info.external_attr=(stat.S_IFREG | (0o755 if p.endswith(".sh") else 0o644))<<16
            z.writestr(info,b,compress_type=ZIP_DEFLATED,compresslevel=9)
    with ZipFile(destination) as z:
        if z.testzip() is not None:
            raise ValueError("Corrupt checkpoint")
        for p,h in meta["files"].items():
            if sha(z.read(p)) != h:
                raise ValueError(f"Archive has the wrong bytes for {p}")
    print(len(entries), destination.stat().st_size, sha(destination.read_bytes()))

if __name__=="__main__":
    build(Path(sys.argv[1]),sys.argv[2:])
