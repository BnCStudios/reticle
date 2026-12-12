#!/usr/bin/env python3
"""Verify current Date evidence and reconstruct the exact historical String source."""
import gzip
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

D=Path(__file__).resolve().parent
repo=D.parents[2]
standards=D.parent
src=Path('zig-browser-js-core-v4/src')
prior_dirs=('native-js-array-like-wide','native-js-string-protocol')
def verify(path):
    subprocess.run([sys.executable,str(path)],check=True)
verify(D/'verify_receipt.py')
with tempfile.TemporaryDirectory(prefix='zig-js-receipt-') as hold:
    isolated=Path(hold)
    (isolated/src).mkdir(parents=True)
    for name in ('vm.zig','object_heap.zig','string_protocol.zig','date_time.zig'):
        shutil.copy(repo/src/name,isolated/src/name)
    for name in prior_dirs:
        shutil.copytree(standards/name,isolated/'zig-browser-compliance-v5/standards'/name)
    reverse=isolated/'date-transition.patch'
    reverse.write_bytes(gzip.decompress((D/'date-from-string-source.patch.gz').read_bytes()))
    subprocess.run(['git','apply','--reverse','--check',str(reverse)],cwd=isolated,check=True)
    subprocess.run(['git','apply','--reverse',str(reverse)],cwd=isolated,check=True)
    verify(isolated/'zig-browser-compliance-v5/standards/native-js-string-protocol/verify_receipt.py')
print('Both the live Date source and exact reconstructed String predecessor verify.')
