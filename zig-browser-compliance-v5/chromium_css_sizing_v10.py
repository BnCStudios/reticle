"""Exact control geometry on a bounded flat-flow size model; local Chromium only."""
import argparse
from collections import Counter
import json
from pathlib import Path

from chromium_css_geometry import Case, native, projected, reference, WIDTH, HEIGHT
from chromium_gate import chromium_identity


def cases():
    inventory = [
        ("percent against containing width", "width:50%;height:26px"),
        ("percent independent of local margins and padding", "width:25%;margin:2px 9px 0 11px;padding:4px 8px"),
        ("percentage border-box", "width:75%;box-sizing:border-box;padding:3px 7px;border-width:2px;border-color:#008000"),
        ("auto width with max-width", "max-width:201px"),
        ("explicit width with min-width", "width:60px;min-width:99px"),
        ("explicit width with max-width", "width:230px;max-width:99px"),
        ("minimum overrides conflicting maximum", "width:130px;min-width:140px;max-width:110px"),
        ("percentage maximum clamps absolute width", "width:300px;max-width:25%"),
        ("percentage minimum clamps absolute width", "width:90px;min-width:50%"),
        ("bound that does not clamp preferred width", "width:99px;min-width:32px;max-width:250px"),
        ("border-box maximum includes padding and border", "width:400px;max-width:220px;box-sizing:border-box;padding:3px 11px;border-width:3px;border-color:#008000"),
        ("content-box maximum precedes padding and border", "width:400px;max-width:220px;padding:3px 11px;border-width:3px;border-color:#008000"),
        ("percentage and absolute widths share source-order slot", "width:25%;width:143px"),
        ("important percentage overrides a later absolute width", "width:50%!important;width:143px"),
    ]
    out = [Case(f"CSS-S{i:03}", label, "compositor", f"button{{{declarations}}}", "<button>A</button>")
           for i, (label, declarations) in enumerate(inventory, 1)]
    out.append(Case("CSS-S015", "flat ordinary flow, single block", "block",
                    "button{width:50%;max-width:210px;height:26px}", "<button>A</button>"))
    return out


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium", type=Path, required=True)
    p.add_argument("--before", type=Path, help="Optional independent baseline executable")
    p.add_argument("--after", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    chrome, version, digest = chromium_identity(args.chromium, "158.0.8127.107")
    inventory = cases()
    rows = []
    phases = ("before", "after") if args.before else ("after",)
    for case, chrome_row in zip(inventory, reference(chrome, inventory), strict=True):
        if chrome_row.get("viewport") != [WIDTH, HEIGHT]:
            raise ValueError(f"missing Chromium observation or unexpected viewport: {chrome_row}")
        expected = projected(chrome_row)
        if len(expected) != 1 or expected[0]["rect"]["width"] <= 0:
            raise ValueError(f"invalid reference control: {chrome_row}")
        row = {"id": case.id, "feature": case.feature, "mode": case.mode,
               "native_source": case.native_source(), "chromium_source": case.browser_source(),
               "chromium": expected}
        for phase in phases:
            reading = native(getattr(args, phase).resolve(), case)
            row[phase] = {"status": "pass" if reading == expected else "fail", "observation": reading}
        rows.append(row)
    report = {
        "suite": "Chromium-paired flat CSS sizing projections (not WPT)",
        "scope": "Exact per-control x/y/width/height and authored paint fields, with explicit Chromium compositor or block reset",
        "chromium": {"version": version, "launcher_sha256": digest},
        "counts": {phase: dict(Counter(row[phase]["status"] for row in rows)) for phase in phases},
        "cases": rows,
    }
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(report["counts"])
    return int(any(row["after"]["status"] != "pass" for row in rows))


if __name__ == "__main__":
    raise SystemExit(main())
