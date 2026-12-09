"""Extract a source ZIP, rebuild, and prove the 230-case Chromium baseline."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from package_v7 import verify_names

def verify(package, zig, chrome):
    with TemporaryDirectory(prefix="zig-v7-check-") as tmp:
        root=Path(tmp)
        with ZipFile(package) as z:
            names=z.namelist()
            verify_names(names)
            manifest=json.loads(z.read("CHECKPOINT.json"))
            if manifest["checkpoint"]!=7 or set(names)!=set(manifest["files"])|{"CHECKPOINT.json"}:
                raise ValueError("Archive inventory differs from its manifest.")
            for path,sha in manifest["files"].items():
                if hashlib.sha256(z.read(path)).hexdigest()!=sha:
                    raise ValueError("Archive member checksum differs: "+path)
            z.extractall(root)
        suite=root/"zig-browser-compliance-v5"
        env=dict(os.environ,PYTHONDONTWRITEBYTECODE="1")
        py=[sys.executable,"-B"]
        def call(command,cwd):
            subprocess.run(command,cwd=cwd,env=env,check=True,timeout=180)
        modules=("zig-browser-js-core-v4","zig-browser-css-intake","zig-browser-html-oracle-v6")
        with ThreadPoolExecutor(max_workers=2) as pool:
            list(pool.map(lambda m:call([str(zig),"build","-Doptimize=ReleaseSafe","-j2"],root/m),modules))
        call(py+["-m","unittest","test_chromium_gate","test_html_chromium","test_chromium_progress",
                 "test_chromium_html_holdout","test_chromium_css_geometry","test_runner"],suite)
        call(py+["chromium_gate.py","--chromium",str(chrome),"--expected-version","158.0.8127.107",
                 "--output","replayed-v7.json"],suite)
        if (suite/"replayed-v7.json").read_bytes() != (suite/"chromium-230-after-v7.json").read_bytes():
            raise ValueError("Fresh rebuild Chromium paired evidence did not reproduce.")
        data=root/"zig-browser-html-oracle-v6/data"
        call(py+["generate_named.py","--output","table.zig"],data)
        if (data/"table.zig").read_bytes()!=(data.parent/"src/text_named.zig").read_bytes():
            raise ValueError("Generated named table did not reproduce.")
        print("PASS: archive checksums, pure Zig rebuild, 28 harness tests, all 230 paired results, and exact WHATWG table regeneration.")

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for a in ("zip","zig","chromium"): p.add_argument(a,type=Path)
    a=p.parse_args()
    verify(*(getattr(a,k).resolve() for k in ("zip","zig","chromium")))
