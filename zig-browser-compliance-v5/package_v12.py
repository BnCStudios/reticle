"""Build a private source and repeatable evidence kit without external checkout payloads."""
import hashlib
import json
from pathlib import Path
import stat
import sys
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo
from package_v9 import verify_names

ROOT = Path(__file__).resolve().parent.parent
PREV = "f6f803d1b320c6ba28d5def82e80e7c2ff5982a87e1df4af40fa8e104b549792"
DOC = "zig-browser-test-profile-v8/UPSTREAM_V12.md"
FILES = [
    "zig-browser-test-profile-v8/" + name for name in (
        "build.zig", "upstream.py", "upstream_catalog.py", "UPSTREAM_V12.md",
        "wpt-catalog-v12.json", "upstream-summary-v12.json",
    )
] + [
    "zig-browser-compliance-v5/standards/" + name for name in (
        "wide_html.py", "wide_html_test.py", "wide_html_report.json", "wide_html.md",
        "wide_js.py", "wide_js_test.py", "wide_js_report.json", "wide_js_README.md",
        "wide_js_inventory.jsonl.gz",
        "wide_css.py", "wide_css_test.py", "wide_css_report.json", "wide_css.md",
    )
] + ["zig-browser-compliance-v5/package_v12.py"]


def sha(data):
    return hashlib.sha256(data).hexdigest()


def build(out):
    archive = ROOT / "zig-browser-checkpoint-11.zip"
    if sha(archive.read_bytes()) != PREV:
        raise ValueError("Wrong checkpoint 11 archive")
    with ZipFile(archive) as z:
        verify_names(z.namelist())
        m = json.loads(z.read("CHECKPOINT.json"))
        files = {p:z.read(p) for p in m["files"]}
        assert set(z.namelist()) == set(files) | {"CHECKPOINT.json"}
        assert all(sha(b) == m["files"][n] for n,b in files.items())
    for p in FILES:
        path = ROOT / p
        if not path.is_file() or path.is_symlink() or ROOT not in path.resolve().parents:
            raise ValueError(f"Invalid source file: {p}")
        files[p] = path.read_bytes()
    files["README.md"] = files[DOC]
    m = {"format":1,"checkpoint":12,"base_sha256":PREV,
         "files":{k:sha(v) for k,v in sorted(files.items())},"evidence_index":DOC}
    files["CHECKPOINT.json"] = (json.dumps(m,indent=2)+"\n").encode()
    verify_names(list(files))
    with ZipFile(out, "w", compression=ZIP_DEFLATED, compresslevel=9) as z:
        for p,b in sorted(files.items()):
            if b"-----BEGIN " + b"PRIVATE KEY-----" in b:
                raise ValueError("Refusing credentials in evidence kit")
            info = ZipInfo(p,(2026,12,8,0,0,0))
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | (0o755 if p.endswith(".sh") else 0o644)) << 16
            z.writestr(info,b,compress_type=ZIP_DEFLATED,compresslevel=9)
    with ZipFile(out) as z:
        assert z.testzip() is None
    print(len(files), out.stat().st_size)

if __name__ == "__main__":
    build(Path(sys.argv[1]))
