"""Authored real Ahem first-baseline comparison; never official WPT credit."""
import argparse
from pathlib import Path
import importlib.util
import json
import subprocess
from tempfile import TemporaryDirectory

ROOT = next(p for p in Path(__file__).resolve().parents if (p / "zig-browser-compliance-v5").is_dir())
D = ROOT / "zig-browser-compliance-v5/standards/goal-css54"
S = importlib.util.spec_from_file_location("standards", D / "ahem-controls.py")
m = importlib.util.module_from_spec(S)
S.loader.exec_module(m)
h, w, doc = m.h, m.w, m.doc
CHILDREN = '<div id="a">X</div><div id="b">p</div><div id="c"/>'
BASE = "#a{width:30px;height:30px;padding-top:3px;font:20px/20px Ahem;background:yellow}#b{width:30px;height:30px;padding-top:1px;font:30px/30px Ahem;background:lime}#c{width:15px;height:12px;background:blue}#after{width:120px;height:5px;background:gray}"
MARK = '<div id="after"/>'
FLEX = BASE + "#f{display:flex;align-items:baseline;column-gap:8px}#b{margin:5px 0 2px}#c{margin-top:2px}"
REF = BASE + "#a,#b,#c,#after{position:absolute}#a{left:0;top:11px}#b{left:38px;top:5px}#c{left:76px;top:18px}#after{left:0;top:44px}"


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--candidate", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    native = a.candidate.resolve(strict=True)
    profile = (*h.PROFILE, "--static-xhtml", *h.AHEM_FLAGS)
    inputs = {
        "group": doc(FLEX, '<div id="f">' + CHILDREN + '</div>' + MARK),
        "override": doc(FLEX + "#f{align-items:start}#a,#b,#c{align-self:baseline}",
                        '<div id="f">' + CHILDREN + '</div>' + MARK),
    }
    ref = doc(REF, CHILDREN + MARK)
    outcomes = {}
    original = h.original
    try:
        for label, raw in inputs.items():
            with TemporaryDirectory(prefix="v55-baseline-") as td:
                pictures = [w.zig_pixels(native, h.m.RASTER, source, Path(td), side, native_args=profile)
                            for source, side in ((raw, "test"), (ref, "reference"))]
            native_errors = [x for x in pictures if isinstance(x, dict)]
            row = {"test": f"controls/{label}.xht", "reference": f"controls/{label}-ref.xht",
                   "test_mime": "application/xhtml+xml", "reference_mime": "application/xhtml+xml",
                   "operator": "=="}
            h.original = lambda _row, side, _blobs: ref if side == "reference" else raw
            h.chromium([row], {})
            outcomes[label] = {"native": {"status": "refused", "errors": native_errors} if native_errors
                                else w.pair_status(*pictures, "=="), "chromium": row["chromium"]}
    finally:
        h.original = original
    denied = {}
    for label, css in (("column", "#f{flex-direction:column}"), ("wrap_reverse", "#f{flex-wrap:wrap-reverse}")):
        raw = doc(FLEX + css, '<div id="f">' + CHILDREN + '</div>' + MARK)
        q = subprocess.run([str(native), "snapshot", "--viewport", "800", "600", *profile],
                           input=raw, capture_output=True, timeout=8)
        denied[label] = not q.stdout and q.returncode != 0
    report = {"authored_only": True, "native_sha256": h.m.digest(native), "chromium_sha256": h.m.helper.CHROME_SHA,
              "atomic_refusals": denied, "outcomes": outcomes}
    a.output.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))
    return int(not all(denied.values()) or any(v["status"] != "pass" or not v.get("font_actually_requested", True)
                                              for row in outcomes.values() for v in row.values()))


if __name__ == "__main__":
    raise SystemExit(main())
