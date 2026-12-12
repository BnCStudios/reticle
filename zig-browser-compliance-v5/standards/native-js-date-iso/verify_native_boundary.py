"""Compare the native deterministic scope with both frozen offline Chrome time zones."""
import argparse
import json
from pathlib import Path
import subprocess

D = Path(__file__).resolve().parent
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('native', type=Path)
p.add_argument('--output', type=Path)
args = p.parse_args()

# Deliberate scope distinctions, independent of what the native binary emits.
HELD = {
    '1970-01-01T00:01:02.3Z', '1970-01-01T00:01:02.1234Z',
    '1970-01-01T00:00+1234', '1970-01-01T00:00', '1970-01-01 01:00',
    '1970-01-01t00:00z', '1970-01-01Z', '2020-00', '2020-13', '2020-01-00',
    '2020-01-32', '-000000', '-000000-01', '-000000-01-01',
    'Thu, 01 Jan 1970 00:00:00 GMT', '2020/01/01', '01/02/2020', '2020-1-1',
    ' 1970-01-01 ', '2020-01-01T00:00:00.000Z\x00', '2020-01-01T00:00+00:00:00',
    'not a date',
}
proof = json.loads((D/'chromium-boundary.json').read_text())
west, east = (proof['contexts'][n] for n in ('America/Los_Angeles', 'Asia/Kathmandu'))
rows = []
for a, b in zip(west, east, strict=True):
    source = a['input']
    assert source == b['input']
    literal = json.dumps(source)
    expected_parse = str(a['parse'])
    expected_constructed = str(a['constructed'])
    cases = [f'Date.parse({literal})', f'new Date({literal}).valueOf()']
    tied = a == b
    if source not in HELD:
        assert tied, source
    out = {}
    for name, expr, expected in zip(('parse', 'constructed'), cases, (expected_parse, expected_constructed), strict=True):
        statement = f'assert.sameValue({expr}, {expected});'
        result = subprocess.run([args.native.resolve(), '--phase-json'], input=statement, text=True,
                                capture_output=True, timeout=10, check=True)
        assert not result.stderr, (source, result.stderr)
        native = json.loads(result.stdout)
        if source in HELD:
            assert (native['error_name'], native['assertions']) == ('UnsupportedSyntax', 0), (source, native)
        else:
            assert not native['error_name'] and native['assertions'] == 1 and not native['assertion_failed'], (source,native)
        out[name] = native
    rows.append(dict(input=source, same_in_both_chromium_contexts=tied, scope='held' if source in HELD else 'agreed', native=out))
assert len(rows) == 51 and {row['input'] for row in rows if row['scope']=='held'} == HELD
report = dict(exact=len(rows)-len(HELD), held=len(HELD), rows=rows)
if args.output:
    args.output.write_text(json.dumps(report, indent=2)+'\n')
print(f"{report['exact']} inputs match both Chrome time zones via both APIs; {report['held']} held by both APIs.")
