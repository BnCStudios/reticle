"""Rebuild the pinned WPT HTML tree pilot and prove all case outcomes replay."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from package_v9 import verify_names

def verify(package,zig,browser):
    with TemporaryDirectory(prefix="wpt-html-tree-v9-") as tmp:
        root=Path(tmp)
        with ZipFile(package) as packed:
            names=packed.namelist()
            verify_names(names)
            m=json.loads(packed.read("CHECKPOINT.json"))
            if m["checkpoint"]!=9 or set(names)!=set(m["files"])|{"CHECKPOINT.json"}:
                raise ValueError("Archive manifest mismatch.")
            for path,sha in m["files"].items():
                if hashlib.sha256(packed.read(path)).hexdigest()!=sha:
                    raise ValueError("Archive entry changed: "+path)
            packed.extractall(root)
        p=root/"zig-browser-test-profile-v8"
        env=dict(os.environ,PYTHONDONTWRITEBYTECODE="1")
        args=[str(zig),"build","test-wpt-tree","-j2","-Dchromium="+str(browser)]
        result=subprocess.run(args,cwd=p,env=env,timeout=180)
        if result.returncode!=1:
            raise ValueError("Known upstream mismatches should return exit 1.")
        out=p/"zig-out/parity/wpt-tree"
        reference=(root/"zig-browser-compliance-v5/standards/wpt-tree-pilot.json").read_bytes()
        if (out/"wpt-tree.json").read_bytes()!=reference or (out/"summary.json").read_bytes()!=(p/"profile-wpt-tree-v9.json").read_bytes():
            raise ValueError("Results after rebuilding the archive did not reproduce.")
        counts=json.loads(reference)["counts"]
        assert counts["compared"]==counts["chromium_matches_upstream"]==110
        assert counts["zig_matches_upstream"]==counts["zig_matches_chromium"]==94
        assert counts["out_of_scope"]==1 and counts["not_run"]==0
        print("PASS: exact manifest and Chromium-observed WPT tree pilot reproduced after source rebuild.")

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("zip","zig","chromium"): p.add_argument(key,type=Path)
    a=p.parse_args()
    verify(*(getattr(a,k).resolve() for k in ("zip","zig","chromium")))
