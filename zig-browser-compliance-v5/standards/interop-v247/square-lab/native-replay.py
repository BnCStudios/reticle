#!/usr/bin/env python3
"""Detached exact native square-tile comparison using pre-pinned fixture inputs."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

ASSETS = {
    'meta-gradient.png': '19576844b19b7d7c550b4e85bd1ac90e03e664041939b39051fc925c499a53f5',
    'meta-gradient-dark.png': 'cb156e89c95317463bc768758cc474a09151856bade4821bcc23b3cccdecdea0',
}
RGB = {
    'light.rgb': 'b1efdba93f90dd9a4fcd190d9824568847e637dd8d49e430adf839f1b4a108c9',
    'dark.rgb': '802fd8ee10e2114bbbdba78f1f6659b050041446d1429b836140a3a76d95a5ed',
}

def pinned(root, pins):
    results = {}
    for name, expected in pins.items():
        data = (root/name).read_bytes()
        if hashlib.sha256(data).hexdigest() != expected:
            raise SystemExit(f'Incorrect fixture hash: {name}')
        results[name] = data
    return results

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ('assets','oracles','zig','style-src','conic-png'):
        p.add_argument('--'+name, type=Path, required=True)
    p.add_argument('--global-cache', type=Path)
    p.add_argument('--verify-only', action='store_true')
    args = p.parse_args()
    files = pinned(args.assets,ASSETS)|pinned(args.oracles,RGB)
    src = Path(__file__).resolve().parent
    for root, names in [(src,['square_receiver.zig','native-oracle.zig']),
                        (args.style_src,['background_q4.zig','indexed_png.zig'])]:
        files |= {name:(root/name).read_bytes() for name in names}
    if args.verify_only:
        print('Four exact fixture byte sources verified; no native execution.')
        return
    with tempfile.TemporaryDirectory(prefix='square-native-replay-') as tmp:
        stage = Path(tmp)
        for n,b in files.items():
            (stage/n).write_bytes(b)
        env = os.environ.copy()
        env['ZIG_GLOBAL_CACHE_DIR'] = str(args.global_cache.resolve() if args.global_cache else stage/'global')
        subprocess.run([
            str(args.zig.resolve(strict=True)), 'test','--test-filter','detached square receiver',
            '-fno-llvm','-fno-lld','-OReleaseSafe','--cache-dir',str(stage/'cache'),
            '--dep','conic_png','-Mroot='+str(stage/'native-oracle.zig'),
            '--dep','cascade','-Mconic_png='+str(args.conic_png.resolve(strict=True)),
            '-Mcascade='+str((args.style_src/'cascade.zig').resolve(strict=True))],
            check=True, cwd=stage, env=env)

if __name__ == '__main__':
    main()
