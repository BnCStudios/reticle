"""Package only explicitly reviewed source and synthetic checkpoint examples."""
import hashlib
import json
import re
import sys
from pathlib import Path, PurePosixPath
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parent.parent
BASE = ROOT / 'zig-browser-checkpoint-02.zip'
SOURCE = {
    'zig-browser-style': ('src/cascade.zig', 'README.md'),
    'zig-browser-layout': ('layout.zig', 'README.md'),
    'zig-browser-runtime-v3': ('README.md', 'build.zig*', 'src/*.zig', 'tests/*.py', 'demo/*.json', 'demo/*.svg'),
    'zig-browser-css-intake': ('README.md', 'build.zig', 'src/*.zig', 'test/*.py'),
    'zig-browser-styled-runtime-v3': ('README.md', 'build.zig*', 'src/*.zig', 'test/*.py', 'tests/*.py', 'demo/*.json', 'demo/*.html', 'demo/*.svg'),
    'zig-browser-network-history-v3': ('README.md', 'build.zig*', 'src/*.zig', 'tests/*.py'),
    'zig-browser-sinebar-v3': ('README.md', 'build.zig*', 'src/*.zig', 'src/*.txt', 'test_replay.py', 'fixture.sbtr'),
    'zig-browser-event-lab-v3': ('README.md', 'build.zig', 'src/*.zig', 'src/*.js', 'test/*.py'),
    'zig-browser-capability-v3': ('README.md', '*.py', 'run-tests.sh'),
    'zig-browser-js-comparison-v3': ('README.md', '*.py', '*.json', '*.c', '*.js', 'src/*.c', 'src/*.js', 'tests/*.py', 'run-tests.sh'),
    'zig-browser-worker-v3': ('README.md', '*.py', 'run-tests.sh'),
    'zig-browser-session-v3': ('README.md', 'build.zig', 'src/*.zig', 'test_cli.py'),
    'zig-browser-trace-v3': ('README.md', 'expected.json', 'run-tests.sh', '*.mjs'),
    'zig-browser-conformance-v3': ('README.md', 'corpus.py', 'fixtures.json', 'test*.py'),
    'zig-browser-comparison-v3': ('README.md', 'cases.json', 'compare.py', 'report.cloud.json', 'test_compare.py'),
    'zig-browser-milestones-v3': ('README.md', 'EVIDENCE.md', 'package.py', 'verify_unpack.py'),
}

def verify_names(names):
    pattern = re.compile(r"(?:zig-browser-[a-z0-9-]+|zig-headless)/(?:[.a-zA-Z0-9_-]+/)*[.a-zA-Z0-9_-]+\Z")
    if len(names) != len(set(names)):
        raise ValueError("duplicate archive name")
    for name in names:
        if name in {"CHECKPOINT.json", "README.md"}:
            continue
        parts = PurePosixPath(name).parts
        if not pattern.fullmatch(name) or any(p in {'.', '..', '.git', 'zig-out', '.zig-cache', 'zig-pkg', 'build', 'cache'} for p in parts):
            raise ValueError(f"invalid archive name: {name}")

def build(destination):
    with ZipFile(BASE) as base:
        names = base.namelist()
        verify_names(names)
        members = {n: base.read(n) for n in names}
    previous = json.loads(members.pop('CHECKPOINT.json'))
    provenance = previous['files']
    if set(provenance) != set(members):
        raise ValueError('base archive manifest does not cover its exact contents')
    if any(hashlib.sha256(data).hexdigest() != provenance[name] for name, data in members.items()):
        raise ValueError('base archive hash mismatch')
    for dirname, patterns in SOURCE.items():
        for pattern in patterns:
            for file in (ROOT / dirname).glob(pattern):
                if file.is_symlink() or not file.is_file():
                    raise ValueError(f"not a regular source file: {file.name}")
                members[file.relative_to(ROOT).as_posix()] = file.read_bytes()
    manifest = {
        'format': 1, 'checkpoint': 3,
        'base_sha256': hashlib.sha256(BASE.read_bytes()).hexdigest(),
        'files': {name: hashlib.sha256(data).hexdigest() for name, data in sorted(members.items())},
        'evidence_index': 'zig-browser-milestones-v3/EVIDENCE.md'
    }
    members['CHECKPOINT.json'] = (json.dumps(manifest, indent=2) + '\n').encode()
    verify_names(list(members))
    with ZipFile(destination, 'w', compression=ZIP_DEFLATED) as archive:
        for name, data in sorted(members.items()):
            info = ZipInfo(name, (2026, 12, 8, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (0o100755 if name.endswith('.sh') else 0o100644) << 16
            archive.writestr(info, data, compress_type=ZIP_DEFLATED)
    with ZipFile(destination) as archive:
        if archive.testzip() is not None:
            raise ValueError("corrupt archive")
    print(f"{len(members)} entries, {destination.stat().st_size} bytes")

if __name__ == '__main__':
    build(Path(sys.argv[1]))
