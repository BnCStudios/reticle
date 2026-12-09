"""Rebuild and run the demo entirely from an extracted source archive."""
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
import xml.etree.ElementTree as ET
from zipfile import ZipFile
from package import verify_names

def verify(archive, zig):
    with tempfile.TemporaryDirectory(prefix='zig-browser-demo-') as temp:
        root = Path(temp)
        with ZipFile(archive) as package:
            verify_names(package.namelist())
            manifest = json.loads(package.read('CHECKPOINT.json'))
            assert manifest['checkpoint'] == 3
            assert set(manifest['files']) == (set(package.namelist()) - {'CHECKPOINT.json'})
            for name, digest in manifest['files'].items():
                assert hashlib.sha256(package.read(name)).hexdigest() == digest, name
            package.extractall(root)
        runtime = root / 'zig-browser-runtime-v3'
        env = os.environ.copy()
        env['PYTHONDONTWRITEBYTECODE'] = '1'
        subprocess.run([zig, 'build', 'audit', '-j2', '--summary', 'all'], cwd=runtime, env=env, check=True, timeout=180)
        subprocess.run([zig, 'build', '-j2'], cwd=runtime, env=env, check=True, timeout=180)
        subprocess.run([sys.executable, 'tests/demo.py', 'zig-out/bin/zig-browser-runtime', 'fresh'], cwd=runtime, env=env, check=True, timeout=15)
        snapshot = json.loads((runtime / 'fresh/snapshot.json').read_bytes())
        agent = json.loads((runtime / 'fresh/agent-view.json').read_bytes())
        view = (runtime / 'fresh/human-view.svg').read_text()
        assert snapshot.pop('svg') == view
        assert snapshot == agent
        assert [item['name'] for item in agent['actions']] == ['Confirm shift']
        assert ET.fromstring(view).tag.endswith('svg')
        for suffix in ('snapshot.json', 'agent-view.json', 'human-view.svg'):
            assert (runtime / 'fresh' / suffix).read_bytes() == (runtime / 'demo' / suffix).read_bytes(), suffix
        styled = root / 'zig-browser-styled-runtime-v3'
        subprocess.run([zig, 'build', 'audit', '-Doptimize=ReleaseSafe', '-j2', '--summary', 'all'],
                       cwd=styled, env=env, check=True, timeout=180)
        subprocess.run([zig, 'build', '-Doptimize=ReleaseSafe', '-j2'],
                       cwd=styled, env=env, check=True, timeout=180)
        subprocess.run([sys.executable, '-B', 'tests/demo.py', 'zig-out/bin/zig-styled-browser', 'fresh'],
                       cwd=styled, env=env, check=True, timeout=15)
        for filename in ('fixture.html', 'human-view.svg', 'agent-view.json'):
            assert (styled / 'fresh' / filename).read_bytes() == (styled / 'demo' / filename).read_bytes(), filename
        agent = json.loads((styled / 'fresh/agent-view.json').read_bytes())
        pic = ET.parse(styled / 'fresh/human-view.svg')
        assert [a['name'] for a in agent['actions']] == ['Confirm shift']
        x, y, w, h = (agent['actions'][0]['rect'][k] for k in ('x', 'y', 'width', 'height'))
        assert (w, h) == (184, 54)
        rects = [tuple(float(el.attrib[k]) for k in ('x', 'y', 'width', 'height'))
                 for el in pic.getroot().findall('{http://www.w3.org/2000/svg}rect')
                 if el.get('x') is not None]
        assert (x, y, w, h) in rects
        print('PASS: both extracted runtimes rebuilt and reproduced all six demonstration files byte-for-byte.')

if __name__ == '__main__':
    verify(Path(sys.argv[1]).resolve(), str(Path(sys.argv[2]).resolve()))
