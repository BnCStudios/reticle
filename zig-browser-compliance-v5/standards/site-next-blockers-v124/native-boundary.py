"""Exact-local archive native snapshot boundary, with optional candidate."""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
from replay import ORIGIN, DOC, PINS

def sha(blob):
    return hashlib.sha256(blob).hexdigest()

p = argparse.ArgumentParser()
for name in ("archive", "pair", "baseline", "report"):
    p.add_argument("--" + name, type=Path, required=True)
p.add_argument("--candidate", type=Path)
a=p.parse_args()
spec=importlib.util.spec_from_file_location("pair", a.pair)
pair=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
assets={route:(a.archive / pin[0]).read_bytes() for route,pin in PINS.items()}
assert all(sha(data) == PINS[route][2] for route,data in assets.items())
flags=["--certify-static","--fixed-first-frame","--standards-body-flow",
       "--viewport","1280","480","--document-path",DOC,"--capture-origin",ORIGIN,
       "--font-regular","/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
       "--font-bold","/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"]
for route in assets:
    if route != DOC:
        flags.extend(("--capture-sheet",route))

results={}
for label,exe in (("baseline",a.baseline),("candidate",a.candidate)):
    if not exe:
        continue
    rows=[]
    for offset in (None,0,160,228):
        with pair.loopback({route: (data, PINS[route][1]) for route, data in assets.items()}) as (port,seen):
            cmd=[str(exe.resolve()),str(port),*flags]
            if offset is not None:
                cmd.extend(("--scroll",str(offset)))
            child=subprocess.run(cmd,stdin=subprocess.DEVNULL,capture_output=True,timeout=30)
        if offset is None:
            frame=json.loads(child.stdout)
            assert child.returncode==0 and seen==[["GET",route] for route in assets], (child.returncode, seen, list(assets), child.stderr[-300:])
            assert frame["actions"] and frame["svg"].startswith("<svg")
        else:
            assert child.returncode!=0 and not child.stdout and not seen
            assert child.stderr.startswith(b"usage: zig-styled-browser"), (offset, child.stderr)
        rows.append(dict(explicit_scroll=offset,exit=child.returncode,requests=list(seen),
                         bytes=len(child.stdout),stdout_sha256=sha(child.stdout)))
    results[label]={"renderer_sha256":sha(exe.read_bytes()),"cases":rows}
if a.candidate:
    assert results["candidate"]["cases"] == results["baseline"]["cases"]
a.report.write_text(json.dumps(results,indent=2)+"\n")
