"""Check that recovered HTML can only use the exact opted-in Ahem assets."""
import argparse
from pathlib import Path
import importlib.util
import json
import subprocess
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
S = importlib.util.spec_from_file_location("probe", HERE / "html-ahem-proof.py")
ahem = importlib.util.module_from_spec(S)
S.loader.exec_module(ahem)
h, w, m = ahem.h, ahem.w, ahem.m

start = '<!doctype html><meta charset="utf-8"><link rel="stylesheet" href="/fonts/ahem.css">'
body = '<style>body{margin:0}p{margin:0;font:20px/20px Ahem;color:green}</style><p>X<p>X'
test = (start + body).encode()
ref = (start + '<style>body{margin:0}div{width:20px;height:40px;background:green}</style><div></div>').encode()


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--candidate", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    c = a.candidate.resolve(strict=True)
    flags = (*h.PROFILE, "--recover-static-html", *h.AHEM_FLAGS)
    with TemporaryDirectory(prefix="v55-recovered-font-") as td:
        imgs = [w.zig_pixels(c, m.RASTER, raw, Path(td), side, native_args=flags)
                for raw, side in ((test, "test"), (ref, "ref"))]
        errors = [x for x in imgs if isinstance(x, dict)]
        native = {"status": "refused", "errors": errors} if errors else w.pair_status(*imgs, "==")
        alt = Path(td) / "altered.css"
        alt.write_bytes((m.SOURCE / h.AHEM_CSS[1:]).read_bytes() + b" ")
        def invoke(raw, options):
            q = subprocess.run([str(c), "snapshot", "--viewport", "800", "600", *options],
                               input=raw, capture_output=True, timeout=8)
            return (q.returncode != 0 and not q.stdout)
        bad = {
            "not_ahem": (test.replace(b"/fonts/ahem.css", b"/other.css"), flags),
            "duplicate_link": (test.replace(b"<style>", b'<link rel="stylesheet" href="/fonts/ahem.css"><style>'), flags),
            "resource_attr": (test.replace(b"rel=", b'crossorigin="anonymous" rel='), flags),
            "active_markup": (test + b"<script>0</script>", flags),
            "font_not_supplied": (test, (*h.PROFILE, "--recover-static-html", "--font-regular", h.REGULAR)),
            "altered_resource": (test, tuple(str(alt) if f == str(m.SOURCE / h.AHEM_CSS[1:]) else f for f in flags)),
        }
        denied = {name: invoke(*args) for name, args in bad.items()}
    outcome = dict(test="controls/recovered-font.html", reference="controls/recovered-font-ref.html",
                   test_mime="text/html", reference_mime="text/html", test_ahem=True, reference_ahem=True, operator="==")
    original = h.original
    try:
        h.original = lambda _row, side, _blobs: ref if side == "reference" else test
        h.chromium([outcome], {})
    finally:
        h.original = original
    report = {"authored_only": True, "native_sha256": m.digest(c), "native": native,
              "chromium": outcome["chromium"], "atomic_refusals": denied}
    a.output.write_text(json.dumps(report, indent=2) + "\n")
    print(report)
    return int(native["status"] != "pass" or outcome["chromium"]["status"] != "pass"
               or not outcome["chromium"].get("font_actually_requested") or not all(denied.values()))


if __name__ == "__main__":
    raise SystemExit(main())
