"""Validate the checkpoint archive and run the real extended gate from fresh source."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from package_v9 import verify_names


def verify(package, zig, chromium, rasterizer):
    with TemporaryDirectory(prefix="zig-parity-v10-") as td:
        root = Path(td)
        with ZipFile(package) as packed:
            names = packed.namelist()
            verify_names(names)
            manifest = json.loads(packed.read("CHECKPOINT.json"))
            if manifest["checkpoint"] != 10 or set(names) != set(manifest["files"]) | {"CHECKPOINT.json"}:
                raise ValueError("Archive inventory mismatch")
            for path, digest in manifest["files"].items():
                if hashlib.sha256(packed.read(path)).hexdigest() != digest:
                    raise ValueError(f"Archive hash mismatch: {path}")
            packed.extractall(root)
        profile = root / "zig-browser-test-profile-v8"
        cmd = [str(zig),"build","test-extended","-j2","-Dchromium="+str(chromium),
               "-Dsvg-rasterizer="+str(rasterizer)]
        subprocess.run(cmd,cwd=profile,timeout=420,check=True)
        summary_file = profile/"zig-out/parity/extended/summary.json"
        summary = json.loads(summary_file.read_bytes())
        expected = json.loads((profile/"profile-summary-v10.json").read_bytes())
        if summary != expected:
            raise ValueError("Freshly built extended profile did not reproduce the published result")
        strict = subprocess.run(cmd+["-Dstrict=true"],cwd=profile,timeout=420)
        strict_summary = json.loads(summary_file.read_bytes())
        if strict.returncode != 1 or strict_summary != {**summary,"strict":True}:
            raise ValueError("Strict mode did not reject exactly the recorded open gaps")
        print("PASS: archive inventory, clean source rebuild, extended parity profile, and strict fail-closed.")

if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    for key in ("zip","zig","chromium","rasterizer"):
        parser.add_argument(key,type=Path)
    args=parser.parse_args()
    verify(*(getattr(args,key).resolve(strict=True) for key in ("zip","zig","chromium","rasterizer")))
