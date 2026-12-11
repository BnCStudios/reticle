#!/usr/bin/env python3
"""Run the typed startup lab with an exact caller-supplied local HTML snapshot."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

HTML_SHA256 = '022a3727ba58f70020ab9a48ac27d510e4881426f75db6d5838f044e1ed18430'

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--html', type=Path, required=True, help='Frozen local HTML body; current deployments do not qualify')
    p.add_argument('--zig', type=Path, help='Existing native compiler executable')
    p.add_argument('--browser-tree', type=Path, help='Native browser_tree.zig source root')
    p.add_argument('--dom', type=Path, help='Native dom.zig source root')
    p.add_argument('--global-cache', type=Path, help='Optional existing Zig cache')
    p.add_argument('--verify-only', action='store_true', help='Verify frozen HTML identity without Zig')
    a = p.parse_args()
    original = a.html.read_bytes()
    if len(original) != 2085 or hashlib.sha256(original).hexdigest() != HTML_SHA256:
        raise SystemExit('Frozen HTML identity mismatch')
    if a.verify_only:
        print(f'Frozen HTML identity verified: {HTML_SHA256}; no execution.')
        return
    if not all((a.zig, a.browser_tree, a.dom)):
        p.error('--zig, --browser-tree and --dom required unless --verify-only')
    source = Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory(prefix='typed-startup-proof-') as raw:
        d = Path(raw)
        (d/'original.html').write_bytes(original)
        for name in ('startup_plan.zig', 'import_map.zig', 'oracle.zig'):
            (d/name).write_bytes((source/name).read_bytes())
        env = os.environ.copy()
        env['ZIG_GLOBAL_CACHE_DIR'] = str(a.global_cache.resolve() if a.global_cache else d/'global-cache')
        subprocess.run([
            str(a.zig.resolve(strict=True)), 'test', '-fno-llvm', '-fno-lld', '-OReleaseSafe',
            '--cache-dir', str(d/'cache'), '--dep', 'browser_tree', '-Mroot='+str(d/'oracle.zig'),
            '--dep', 'dom', '-Mbrowser_tree='+str(a.browser_tree.resolve(strict=True)),
            '-Mdom='+str(a.dom.resolve(strict=True))], cwd=d, env=env, check=True)

if __name__ == '__main__':
    main()
