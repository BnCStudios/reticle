#!/usr/bin/env python3
"""Verify and stage the detached source crop oracle; no network or site credit."""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import subprocess
import tempfile

IMAGE_PINS = {
    'meta-gradient.png': '19576844b19b7d7c550b4e85bd1ac90e03e664041939b39051fc925c499a53f5',
    'meta-gradient-dark.png': 'cb156e89c95317463bc768758cc474a09151856bade4821bcc23b3cccdecdea0',
}
ORACLE_PINS = {
    'cover-dark-auto.rgb': '229a6c42ff189c07c250940d98ea032dcc867070ebabd7bf54bbdcd32fb3773b',
    'cover-light-auto.rgb': '4c8707ae35e0be5c637088bcd5cce838d3525920ca9554c4c4303112d4b23c3b',
    'percent-dark-auto.rgb': '2edae4047a91908d82b9cf0656955fd8ee26883fa5a79e79dc0da88056c4ca84',
    'percent-light-auto.rgb': '45cdaff702e01bdaf50fa16065c8a35efe52acaa84185bf3e1deadbe5239a559',
}

def verified(root, pins):
    for name, expected in pins.items():
        body=(root/name).read_bytes()
        if sha256(body).hexdigest()!=expected:
            raise SystemExit(f'{name}: incorrect byte digest')
        yield name,body

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--style-src', type=Path, required=True, help='Directory with product background_q4.zig and indexed_png.zig')
    p.add_argument('--assets', type=Path, required=True, help='Locally sourced exact upstream PNGs')
    p.add_argument('--oracles', type=Path, required=True, help='Locally generated/pinned Chromium raw RGB witnesses')
    p.add_argument('--zig', type=Path, help='Pinned Zig executable')
    p.add_argument('--global-cache', type=Path, help='Optional existing Zig cache')
    p.add_argument('--verify-only', action='store_true', help='Verify pinned fixture bytes and source existence without running Zig')
    a=p.parse_args()
    files={**dict(verified(a.assets,IMAGE_PINS)),**dict(verified(a.oracles,ORACLE_PINS))}
    src={n:(a.style_src/n).read_bytes() for n in ('background_q4.zig','indexed_png.zig')}
    wrapper=Path(__file__).with_name('oracle.zig').read_bytes()
    if a.verify_only:
        print('Two source PNGs and four separately pinned Chromium RGB witnesses verified; no execution.')
        return
    if a.zig is None:
        p.error('--zig required when executing oracle')
    with tempfile.TemporaryDirectory(prefix='linked-rgb-oracle-') as raw:
        d=Path(raw)
        for n,b in {**files,**src,'oracle.zig':wrapper}.items():
            (d/n).write_bytes(b)
        env=os.environ.copy()
        env['ZIG_GLOBAL_CACHE_DIR']=str(a.global_cache.resolve() if a.global_cache else d/'global-cache')
        subprocess.run([str(a.zig.resolve(strict=True)),'test','-fno-llvm','-fno-lld','-OReleaseSafe',
                        '--cache-dir',str(d/'cache'),str(d/'oracle.zig')], check=True, cwd=d, env=env)

if __name__=='__main__':
    main()
