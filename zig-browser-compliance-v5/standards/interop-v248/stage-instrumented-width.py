#!/usr/bin/env python3
"""Apply the exact diagnostic overlay to an explicit disposable source copy."""
import argparse
from hashlib import sha256
from pathlib import Path
import json,subprocess,tempfile

p=argparse.ArgumentParser(description=__doc__)
p.add_argument('scratch_source_tree',type=Path)
p.add_argument('--apply-to-disposable-copy',action='store_true',required=True)
a=p.parse_args()
here=Path(__file__).resolve().parent
m=json.loads((here/'instrumentation.json').read_bytes())
target=a.scratch_source_tree.resolve(strict=True)
entry=Path('zig-browser-css-intake/src/intake.zig')
known={'step_live_style.zig','step_outer_source.zig','step_owned_width.zig','step_plan_binding.zig'}
if m['entry']!=str(entry) or m['additional_native_sources'].keys()!=known:
    raise SystemExit('Instrumentation file roster has changed')
sha=lambda b:sha256(b).hexdigest()
original=(target/entry).read_bytes()
if sha(original)!=m['base_sha256'] or (target/entry).is_symlink():
    raise SystemExit('Intake is not the pinned source; refusing to patch')
new={f:(here/f).read_bytes() for f in sorted(known)}
if any(sha(b)!=m['additional_native_sources'][f] or (target/entry.parent/f).exists()
       or (target/entry.parent/f).is_symlink() for f,b in new.items()):
    raise SystemExit('A verified module is missing or a scratch path is already occupied')
with tempfile.TemporaryDirectory(prefix='native-tailwind-width-overlay-') as stage:
    d=Path(stage)
    (d/entry.parent).mkdir(parents=True)
    (d/entry).write_bytes(original)
    subprocess.run(['patch','--batch','--fuzz=0','-p1'],cwd=d,input=m['unified_diff'].encode(),check=True)
    candidate=(d/entry).read_bytes()
    if sha(candidate)!=m['instrumented_sha256']:
        raise SystemExit('Patched source failed independent output SHA')
for f,b in new.items():
    (target/entry.parent/f).write_bytes(b)
(target/entry).write_bytes(candidate)
print('Staged the native-width instrumentation; production holds are unchanged.')
