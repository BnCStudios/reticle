#!/usr/bin/env python3
"""Replay independently pinned Chromium/WPT witness inputs against current native byte ingress."""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import subprocess
import tempfile

PINS={
    'gb18030-original.json':'02bab1c5b085010e61c02bee5ee13137ab897208406f09b7abe0077de10a41a1',
    'gbk-original.json':'867682465edc4c9d268824a269c8520c29cf2d4b0af11324bf9bde2d94f1651f',
    'gb18030-pairs.u32':'1a94120ed767b2c46bed4ef74c77562587a3c79187759e0b7499360f169058e0',
    'gbk-pairs.u32':'1a94120ed767b2c46bed4ef74c77562587a3c79187759e0b7499360f169058e0',
}
FILES=('html_bytes.zig','tokenizer.zig','byte_index.zig','japanese_bytes.zig','jis_index.zig',
       'korean_index.zig','big5_index.zig','iso2022jp.zig','gb18030.zig','gb18030_index.zig')

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ('zig','html-src','test-source','reference'):
        p.add_argument('--'+name,required=True,type=Path)
    p.add_argument('--global-cache',type=Path)
    p.add_argument('--verify-only',action='store_true')
    a=p.parse_args()
    actual={}
    for filename,pin in PINS.items():
        raw=(a.reference/filename).read_bytes()
        if sha256(raw).hexdigest()!=pin:
            raise SystemExit('Reference file does not match: '+filename)
        actual[filename]=raw
    if a.verify_only:
        print('Four recorded WPT/dense browser witnesses verified; no native execution.')
        return
    with tempfile.TemporaryDirectory(prefix='gb-native-replay-') as raw:
        out=Path(raw)
        ref=out/'reference'
        ref.mkdir()
        for name,body in actual.items():
            (ref/name).write_bytes(body)
        for name in FILES:
            (out/name).write_bytes((a.html_src/name).read_bytes())
        (out/'decoder-oracle.zig').write_bytes(a.test_source.read_bytes())
        env=os.environ.copy()
        env['ZIG_GLOBAL_CACHE_DIR']=str(a.global_cache.resolve() if a.global_cache else out/'global')
        subprocess.run([str(a.zig.resolve(strict=True)),'test','-fno-llvm','-fno-lld','-OReleaseSafe',
                        '--cache-dir',str(out/'cache'),str(out/'decoder-oracle.zig')], cwd=out, env=env, check=True)

if __name__=='__main__':
    main()
