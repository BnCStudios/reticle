"""Verify source hashes and reproduce the complete scoped Zig test profile."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from package_v8 import verify_names

def verify(zip_path,zig,browser,rasterizer):
    with TemporaryDirectory(prefix="zig-profile-v8-") as tmp:
        root=Path(tmp)
        with ZipFile(zip_path) as z:
            names=z.namelist()
            verify_names(names)
            manifest=json.loads(z.read("CHECKPOINT.json"))
            if manifest["checkpoint"]!=8 or set(names)!=(set(manifest["files"])|{"CHECKPOINT.json"}):
                raise ValueError("Archive membership disagrees with the manifest.")
            for name,digest in manifest["files"].items():
                if hashlib.sha256(z.read(name)).hexdigest()!=digest:
                    raise ValueError("Archive member changed: "+name)
            z.extractall(root)
        path=root/"zig-browser-test-profile-v8"
        env=dict(os.environ,PYTHONDONTWRITEBYTECODE="1")
        flags=["-j2","-Dchromium="+str(browser),"-Dsvg-rasterizer="+str(rasterizer)]
        subprocess.run([str(zig),"build","test-profile",*flags],cwd=path,env=env,check=True,timeout=500)
        reports=path/"zig-out/parity/all"
        expected_summary=(path/"profile-summary-v8.json").read_bytes()
        if (reports/"summary.json").read_bytes()!=expected_summary:
            raise ValueError("Rebuilt run did not reproduce the profile summary.")
        suite=root/"zig-browser-compliance-v5"
        intended={
            "chromium.json":"chromium-230-after-v7.json",
            "html-attributes.json":"chromium-html-attributes-v8.json",
            "wpt-reftest.json":"standards/wpt_chromium_v8_report.json",
        }
        for local,original in intended.items():
            if (reports/local).read_bytes()!=(suite/original).read_bytes():
                raise ValueError("Rebuilt paired report differs: "+local)
        strict=subprocess.run([str(zig),"build","test-test262","-j2","-Dstrict=true"],cwd=path,env=env,
                              capture_output=True,timeout=180)
        if strict.returncode==0 or (path/"zig-out/parity/test262/summary.json").read_bytes()!=(path/"profile-strict-test262-v8.json").read_bytes():
            raise ValueError("Strict Test262 did not reproduce the expected incomplete gate.")
        print("PASS: source rebuild, 230+20 Chromium observations, authentic WPT reftest reports, and strict gap detection.")

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("zip","zig","chromium","inkscape"): p.add_argument(name,type=Path)
    a=p.parse_args()
    verify(*(getattr(a,key).resolve() for key in ("zip","zig","chromium","inkscape")))
