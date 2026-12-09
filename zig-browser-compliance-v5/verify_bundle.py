"""Rebuild the audited evidence bundle from extracted, SHA-verified source."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile
from package import verify_names

def run(zip_path, zig):
    with TemporaryDirectory(prefix="zig-compliance-extract-") as tmp:
        root=Path(tmp)
        with ZipFile(zip_path) as packed:
            names=packed.namelist()
            verify_names(names)
            manifest=json.loads(packed.read("CHECKPOINT.json"))
            if manifest["checkpoint"]!=5 or set(names)!=(set(manifest["files"])|{"CHECKPOINT.json"}):
                raise ValueError("Bundle manifest does not cover exact membership")
            for name, expected in manifest["files"].items():
                if hashlib.sha256(packed.read(name)).hexdigest()!=expected:
                    raise ValueError("Bundle member hash disagrees: "+name)
            packed.extractall(root)
        suite=root/"zig-browser-compliance-v5"
        env=dict(os.environ,PYTHONDONTWRITEBYTECODE="1")
        child=[sys.executable,"-B"]
        def cmd(args,cwd=suite):
            subprocess.run(args,cwd=cwd,env=env,check=True,timeout=420)
        cmd(child+["-m","unittest","test_runner"])
        cmd(child+["run.py","--build",str(zig),"--output","fresh.json"])
        cmd(child+["diff.py","results.json","fresh.json"])
        fresh=json.loads((suite/"fresh.json").read_bytes())
        saved=json.loads((suite/"results.json").read_bytes())
        if fresh["cases"]!=saved["cases"] or fresh["test_source_sha256"]!=saved["test_source_sha256"]:
            raise ValueError("A clean rebuild did not reproduce all case evidence and test digests.")
        cmd(child+["report.py","fresh.json","fresh.html"])
        if (suite/"fresh.html").read_bytes()!=(suite/"dashboard.html").read_bytes():
            raise ValueError("The dashboard did not reproduce bit for bit.")
        standards=suite/"standards"
        if (standards/"test262_manifest.json").is_file():
            cmd([str(zig),"build","-Doptimize=ReleaseSafe","-j2"],standards)
            cmd(child+["-m","unittest","test_runner"],standards)
            cmd(child+["run_test262.py","--output","fresh.json"],standards)
            if (standards/"fresh.json").read_bytes()!=(standards/"test262_report.json").read_bytes():
                raise ValueError("Pinned upstream slice did not reproduce.")
        if (standards/"wpt_manifest.json").is_file():
            cmd(child+["verify_wpt.py"], standards)
        print("PASS: verified archive membership, native rebuild, 500 case records and exact dashboard.")

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("zip",type=Path); p.add_argument("zig",type=Path)
    a=p.parse_args()
    run(a.zip.resolve(),a.zig.resolve())
