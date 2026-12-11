"""Guard exact typed Lab underline output through the normal Zig snapshot CLI."""
from hashlib import sha256
from pathlib import Path
from subprocess import run
from xml.etree import ElementTree as ET
import json
import sys

if len(sys.argv) != 5:
    raise SystemExit("usage: verify.py BASELINE CANDIDATE NOTO_REGULAR NOTO_BOLD")
baseline, candidate, regular, bold = (Path(a).resolve() for a in sys.argv[1:])
for path, pin in (
    (regular, "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"),
    (bold, "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5"),
):
    assert sha256(path.read_bytes()).hexdigest() == pin, path

old = b"rgb(0 188 255 / .5)"
values = (
    old,
    b"lab(70.687% -23.6078 -45.9483)",
    b"lab(70.687% -23.6078 -45.9483 / .5)",
)

def snapshot(binary, fixture, tone):
    result = run(
        [binary, "snapshot", "--viewport", "530", "262", "--certify-static",
         "--fixed-first-frame", "--standards-body-flow",
         "--font-regular", regular, "--font-bold", bold],
        input=fixture.replace(old, tone), capture_output=True, timeout=8,
    )
    return result.returncode, result.stdout, result.stderr

def underline(output):
    root = ET.fromstring(json.loads(output)["svg"])
    (ink,) = [e.attrib for e in root.iter("{http://www.w3.org/2000/svg}rect")
              if e.get("data-kind") == "trusted-underline"]
    return ink

reports = {}
for fixture_name, x, y, width, height in (
    ("tone.html", "48", "148", "125.343750", "2"),
    ("inline.html", "79", "140", "71.109375", "1"),
):
    fixture = Path(__file__).with_name(fixture_name).read_bytes()
    assert fixture.count(old) == 1
    before = [snapshot(baseline, fixture, color) for color in values]
    after = [snapshot(candidate, fixture, color) for color in values]
    assert before[0] == after[0] and after[0][0] == 0 and after[0][2] == b""
    assert before[1][0] == 1 and before[1][1] == b""
    assert after[1][0] == 0 and after[1][1] and after[1][2] == b""
    assert before[2] == after[2] and after[2][0] == 1 and after[2][1] == b""
    assert b"UncertifiedComputedValue" in after[2][2]
    rgba, lab = (underline(after[i][1]) for i in (0, 1))
    assert rgba == {"data-kind": "trusted-underline", "x": x, "y": y,
                    "width": width, "height": height, "fill": "#00bcff",
                    "fill-opacity": "0.50196080"}
    assert lab["fill"].startswith("lab(") and lab["fill"].endswith(")")
    assert [float(v) for v in lab.pop("fill")[4:-1].split()] == [70.687, -23.6078, -45.9483]
    rgba.pop("fill")
    rgba.pop("fill-opacity")
    assert lab == rgba
    reports[fixture_name] = {
        "legacy_rgba_unchanged": len(after[0][1]),
        "legacy_rgba_sha256": sha256(after[0][1]).hexdigest(),
        "opaque_lab_typed": True,
        "extended_alpha_atomically_refused": True,
    }
print(json.dumps(reports, sort_keys=True))
