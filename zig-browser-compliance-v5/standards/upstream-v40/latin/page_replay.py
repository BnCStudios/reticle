#!/usr/bin/env python3
"""Pin a real linked Latin page and refusal holdouts against Chromium and Zig."""
from __future__ import annotations
import argparse
import importlib.util
import json
from pathlib import Path
from io import BytesIO
from PIL import Image, ImageChops
from xml.etree import ElementTree as ET

cases = {
    "latin-text": '<div id=credit>Café fermé / Crème brûlée / São Paulo</div>',
    "single-scalars": '<div id=credit>é ẞ ñ À ë œ</div>',
    "decomposed-guard": '<div id=credit>Cafe\u0301</div>',
    "direction-guard": '<div id=credit>West \u202Eend</div>',
    "script-guard": '<div id=credit>West Ω</div>',
}


# Independent glyph IDs read from the pinned Regular face's Unicode cmap.
expected = {
    "latin-text": [171, 171, 170, 189, 171, 165],
    "single-scalars": [171, 1973, 179, 130, 173, 276],
}


def ink(png, rect):
    box = tuple(int(v) for v in (rect["x"], rect["y"], rect["x"] + rect["width"], rect["y"] + rect["height"]))
    crop = Image.open(BytesIO(png)).convert("RGB").crop(box)
    mask = crop.point(lambda i: 255 if i < 90 else 0).convert("L")
    mask = mask.point(lambda i: 255 if i > 180 else 0)
    return mask


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--linked-proof", type=Path, required=True)
    p.add_argument("--native", type=Path, required=True)
    p.add_argument("--chromium", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    p.add_argument("--inks", default="inkscape")
    p.add_argument("--font-dir", type=Path, default=Path("/usr/share/fonts/truetype/noto"))
    a = p.parse_args()
    spec = importlib.util.spec_from_file_location("linked_reference", a.linked_proof)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    font_paths = {"400": a.font_dir / "NotoSans-Regular.ttf", "700": a.font_dir / "NotoSans-Bold.ttf"}
    font_bytes = {w: f.read_bytes() for w, f in font_paths.items()}
    assert {w: m.hash_(data) for w, data in font_bytes.items()} == m.FONT_PIN
    assert m.hash_(a.chromium.read_bytes()) == m.PIN
    a.output.mkdir(parents=True, exist_ok=True)
    report = {"native_sha256": m.hash_(a.native.read_bytes()), "chromium_sha256": m.PIN, "cases": {}}
    with m.sync_playwright() as pw, pw.chromium.launch(executable_path=str(a.chromium.resolve()),
            chromium_sandbox=True, args=["--disable-background-networking"]) as browser:
        assert browser.version == m.VERSION
        for case, html in cases.items():
            m.CASES[case] = ("", html)
            doc, css = m.sources(case)
            assets = {m.DOC: (doc, "text/html"), m.STYLE: (css, "text/css")}
            if not case.endswith("-guard"):
                chrome, chrome_png = m.chromium(browser, assets, font_bytes)
                (a.output / f"{case}-chromium.png").write_bytes(chrome_png)
            else:
                chrome, chrome_png = None, None  # only checking native refusal, not reference parity
            native, svg = m.native(a.native, assets, font_paths, [])
            info = {"doc_sha256": m.hash_(doc), "css_sha256": m.hash_(css), "native": native, "chromium": chrome}
            report["cases"][case] = info
            if svg is not None and chrome_png is not None:
                native_png = m.raster(svg, a.inks)
                rect = chrome["rows"]["credit"]["rect"]
                credit = [e for e in ET.fromstring(svg).iter() if e.get("fill", "").lower() == "#ecd7bb"]
                assert len(credit) == 1, "expected exactly one native credit background"
                info["native_credit_rect"] = {k: float(credit[0].get(k)) for k in rect}
                info["credit_box_match"] = info["native_credit_rect"] == rect
                ch_mask, na_mask = ink(chrome_png, rect), ink(native_png, rect)
                diff = ImageChops.difference(ch_mask, na_mask)
                info["ink"] = {"chromium_bbox": ch_mask.getbbox(), "native_bbox": na_mask.getbbox(),
                               "chromium_pixels": ch_mask.histogram()[255], "native_pixels": na_mask.histogram()[255],
                               "changed_pixels": diff.histogram()[255]}
                facts = m.svg_facts(svg)
                direct = [int(x.removeprefix("#nu1-")) for x in facts["glyph_references"] if x.startswith("#nu1-")]
                info["expected_direct_glyphs"] = expected[case]
                info["native_direct_glyphs"] = direct
                info["direct_glyph_identity_match"] = direct == expected[case]
                (a.output / f"{case}-native.png").write_bytes(native_png)
                (a.output / f"{case}-native.svg").write_text(svg)
            print(case, native["exit"], info.get("ink"))
    report["positive_covered"] = [k for k, row in report["cases"].items() if row.get("ink", {}).get("native_pixels", 0) > 0 and row.get("direct_glyph_identity_match") and row.get("credit_box_match")]
    report["atomic_refusal"] = [k for k, row in report["cases"].items() if k.endswith("-guard") and row["native"]["exit"] == 1 and row["native"]["stdout_bytes"] == 0 and "UnsupportedText" in "\n".join(row["native"]["stderr"])]
    (a.output / "result.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    return int(len(report["positive_covered"]) != 2 or len(report["atomic_refusal"]) != 3)


if __name__ == "__main__":
    raise SystemExit(main())
