#!/usr/bin/env python3
"""Re-run the native complete-string decoder matrix with pinned raw evidence."""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import subprocess
import tempfile

RAW_SHA='ebcbfaee521303751dfdff051c37857d5f4708be5752b101bb840185252c7c83'
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('html_source_directory',type=Path)
p.add_argument('vectors',type=Path)
p.add_argument('zig',type=Path)
p.add_argument('--global-cache',type=Path)
a=p.parse_args()
body=a.vectors.read_bytes()
assert sha256(body).hexdigest()==RAW_SHA
f=Path(__file__).with_name('japanese-oracle.zig').read_bytes()
with tempfile.TemporaryDirectory(prefix='japanese-decoder-oracle-') as root:
    d=Path(root)
    (d/'byte-vectors.bin').write_bytes(body)
    (d/'japanese-oracle.zig').write_bytes(f)
    for name in ('html_bytes','japanese_bytes','jis_index','byte_index','tokenizer','text_named','text_refs'):
        file=name+'.zig'
        (d/file).write_bytes((a.html_source_directory/file).read_bytes())
    env=os.environ.copy()
    env['ZIG_GLOBAL_CACHE_DIR']=str(a.global_cache.resolve() if a.global_cache else d/'global-cache')
    subprocess.run([str(a.zig.resolve(strict=True)),'test','-fno-llvm','-fno-lld','-OReleaseSafe',
           '--cache-dir',str(d/'cache'),str(d/'japanese-oracle.zig')],check=True,cwd=d,env=env)
