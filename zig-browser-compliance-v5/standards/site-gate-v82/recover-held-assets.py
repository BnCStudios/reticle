#!/usr/bin/env python3
"""Compare available project-owned archive members against previously recorded body pins.

No extraction, browser execution, symlink traversal, or network. Only inspect
direct candidates by size, and bounded ZIP/gzip candidate payloads.
"""
import argparse
from collections import defaultdict
import gzip
import hashlib
import json
from pathlib import Path
import os
import zipfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--project', type=Path, required=True)
parser.add_argument('--pins', type=Path, required=True)
args = parser.parse_args()
project = args.project.resolve()
pins = json.loads(args.pins.read_bytes())
expected = defaultdict(set)
for pin in pins.values():
    expected[pin['bytes']].add(pin['sha256'])
matched = defaultdict(list)

def check(data, location):
    for digest in expected.get(len(data), ()):
        if hashlib.sha256(data).hexdigest() == digest:
            matched[digest].append(location)
            break

roots = sorted({*project.glob('wide-conformance-v*'), *project.glob('site-comparison-v*'),
                *project.glob('dashboard-static-v*'), *project.glob('sri-checkpoint-v*'),
                *project.glob('visuals'), *project.glob('*site*.zip'),
                *project.glob('zig-browser-checkpoint-*.zip')})
examined = dict(raw=0, zip_members=0, gzip_payloads=0)

def examine(file):
    if file.is_symlink() or not file.is_file():
        return
    archive_path = file.relative_to(project).as_posix()
    try:
        if file.stat().st_size in expected:
            check(file.read_bytes(), archive_path)
            examined['raw'] += 1
        if file.suffix == '.zip':
            with zipfile.ZipFile(file) as archive:
                for entry in archive.infolist():
                    if entry.is_dir() or entry.file_size not in expected:
                        continue
                    with archive.open(entry) as stream:
                        check(stream.read(entry.file_size+1), archive_path + '::' + entry.filename)
                    examined['zip_members'] += 1
        elif file.suffix == '.gz':
            # gzip ISIZE is a 32-bit hint only. Bound decoded output regardless.
            with file.open('rb') as stream:
                stream.seek(-4, 2)
                if int.from_bytes(stream.read(4), 'little') not in expected:
                    return
            with gzip.open(file,'rb') as stream:
                check(stream.read(max(expected)+1), archive_path + '::gzip')
            examined['gzip_payloads'] += 1
    except (gzip.BadGzipFile, zipfile.BadZipFile, EOFError, OSError):
        raise RuntimeError(f'Unable to inspect candidate: {archive_path}')

for root in roots:
    if root.is_file():
        examine(root)
    elif root.is_dir() and not root.is_symlink():
        for directory, dirs, files in os.walk(root, followlinks=False):
            dirs[:] = sorted(name for name in dirs
                             if not name.startswith('.') and name not in
                             {'zig-pkg', 'node_modules', 'sandbox-home', 'chromium'})
            for name in sorted(files):
                examine(Path(directory)/name)
print(json.dumps(dict(
    schema=1, scope='Named browser capture/checkpoint paths; raw, ZIP, gzip by historical length and digest.',
    historical_url_pins=len(pins), candidates_examined=examined,
    workspaces=[p.relative_to(project).as_posix() for p in roots],
    results=[dict(url=url, sha256=pin['sha256'], bytes=pin['bytes'],
                  exact_matches=sorted(set(matched[pin['sha256']]))) for url,pin in sorted(pins.items())]),
    indent=2))
