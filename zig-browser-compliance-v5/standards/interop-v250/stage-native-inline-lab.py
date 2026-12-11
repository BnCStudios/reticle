#!/usr/bin/env python3
"""Safely stage an exact diagnostic onto a disposable v247 checkout."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import tempfile

a=argparse.ArgumentParser(description=__doc__)
a.add_argument('scratch',type=Path)
a.add_argument('--apply-to-disposable-copy',action='store_true',required=True)
a=a.parse_args()
home=Path(__file__).resolve().parent
root=a.scratch.resolve(strict=True)
m=json.loads((home/'instrumentation.json').read_bytes())
intake='zig-browser-css-intake/src/'
expected={intake+'intake.zig',intake+'step_triplet_grid.zig','zig-browser-style/src/browser_font_backend.zig'}
expected_new={intake+n for n in ['step_outer_source.zig','step_plan_binding.zig','step_live_style.zig','step_owned_width.zig','step_live_badge.zig']}
if set(m['existing'])!=expected or set(m['additional'])!=expected_new:
    raise SystemExit('Unexpected diagnostic source paths')
digest=lambda b:sha256(b).hexdigest()
orig={}
for name,pin in m['existing'].items():
    p=root/name
    if p.is_symlink(): raise SystemExit(f'Source path is a symlink: {name}')
    orig[name]=p.read_bytes()
    if digest(orig[name])!=pin['before']: raise SystemExit(f'Incorrect source: {name}')
new={}
for name,pin in m['additional'].items():
    p=root/name
    if p.is_symlink() or p.exists(): raise SystemExit(f'Additional source already exists: {name}')
    new[name]=(home/Path(name).name).read_bytes()
    if digest(new[name])!=pin: raise SystemExit(f'Incorrect additional source: {name}')
with tempfile.TemporaryDirectory(prefix='native-steps-overlay-') as temp:
    scratch=Path(temp)
    for name,data in orig.items():
        path=scratch/name
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_bytes(data)
    subprocess.run(['patch','--batch','--fuzz=0','-p1'],cwd=scratch,input=m['unified_diff'].encode(),check=True)
    for name,pin in m['existing'].items():
        new[name]=(scratch/name).read_bytes()
        if digest(new[name])!=pin['after']: raise SystemExit(f'Derived source mismatch: {name}')
for name,data in new.items():
    (root/name).write_bytes(data)
print('Verified all native lab overlay files; no production admission changed')
