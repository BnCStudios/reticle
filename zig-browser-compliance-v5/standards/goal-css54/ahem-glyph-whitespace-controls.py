"""Pinned Ahem authored controls: test native whitespace, glyphs, and face isolation."""
import argparse
import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory

spec = importlib.util.spec_from_file_location("ahem_controls", Path(__file__).with_name("ahem-controls.py"))
controls = importlib.util.module_from_spec(spec)
spec.loader.exec_module(controls)
h, w, doc = controls.h, controls.w, controls.doc


def shape_reference(boxes):
    css = "div{position:absolute;width:20px;background:green}"
    css += "".join(f"#b{i}{{left:{x}px;top:{y}px;height:{height}px}}"
                   for i, (x, y, height) in enumerate(boxes))
    return doc(css, "".join(f'<div id="b{i}"/>' for i in range(len(boxes))))


def verify(binary, output):
    profile = h.PROFILE + ("--static-xhtml",) + h.AHEM_FLAGS
    shapes = [(0, 0, 20), (20, 16, 4), (40, 0, 16), (80, 0, 20)]
    lines = [(20, 0, 20), (40, 16, 4), (0, 40, 16), (40, 40, 20), (0, 60, 10)]
    regular = "div{width:120px;height:20px;font:20px/20px sans-serif;color:green}"
    def glyphs(text, mode, natural=False):
        css = f"#glyphs{{width:120px;font:20px/20px Ahem;white-space:{mode};color:green}}"
        css += "#after{width:20px;height:10px;background:green}"
        return doc(css, f'<div id="glyphs">{text}</div>' + ('<div id="after"/>' if natural else ""))
    standalone = "body{font:20px/20px Ahem;color:green}#after{width:20px;height:10px;background:green}"
    cases = {
        "direct_body_text_before_block": (
            doc(standalone, 'XpÉ X<div id="after"/>'),
            shape_reference(shapes + [(0, 20, 10)]), True),
        "nowrap_glyph_baseline": (glyphs("XpÉ X", "nowrap"), shape_reference(shapes), True),
        "pre_glyph_baseline": (glyphs("XpÉ X", "pre"), shape_reference(shapes), True),
        "pre_wrap_exact_fit": (glyphs("XpÉ X", "pre-wrap"), shape_reference(shapes), True),
        "pre_blank_lines_utf8_and_final_newline": (glyphs(" Xp\n\nÉ X\n", "pre", True), shape_reference(lines), True),
        "regular_with_and_without_registered_link": (
            doc(regular, "<div>XpÉ X</div>"), doc(regular, "<div>XpÉ X</div>", link=""), True),
        "regular_distinct_from_ahem": (doc(regular, "<div>XpÉ X</div>"), glyphs("XpÉ X", "nowrap"), False),
    }
    result = {"authored_only": True, "native_sha256": h.m.digest(binary), "cases": {}}
    original = h.original
    try:
        for name, (test, reference, equal) in cases.items():
            op = "==" if equal else "!="
            with TemporaryDirectory(prefix="ahem-whitespace-") as td:
                imgs = [w.zig_pixels(binary, h.m.RASTER, raw, Path(td), side, native_args=profile)
                        for raw, side in ((test, "test"), (reference, "ref"))]
            errors = [img for img in imgs if isinstance(img, dict)]
            outcome = {"native": {"status": "refused", "errors": errors} if errors else w.pair_status(*imgs, op)}
            result["cases"][name] = outcome
            if name.startswith("regular_"):
                continue
            h.original = lambda _row, side, _blobs: reference if side == "reference" else test
            row = dict(test=f"controls/{name}.xht", reference=f"controls/{name}-ref.xht",
                       test_mime="application/xhtml+xml", reference_mime="application/xhtml+xml", operator=op)
            h.chromium([row], {})
            outcome["chromium"] = row["chromium"]
    finally:
        h.original = original
    output.write_text(json.dumps(result, indent=2) + "\n")
    print({k: [v["status"] for v in case.values()] for k, case in result["cases"].items()})
    return int(not all(v["status"] == "pass" and v.get("font_actually_requested", True)
                       for case in result["cases"].values() for v in case.values()))


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--candidate", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    raise SystemExit(verify(a.candidate.resolve(strict=True), a.output))
