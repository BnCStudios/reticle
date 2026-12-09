"""Data-only opaque RGB differential from pinned WPT JSON-compatible records."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import re

from named_color_reference_v15 import browser, chromium_identity, native

PINS = {
    "color-valid-rgb.html": "30c1f88ce10f762f0778a7756e6d86e8851d9e89a86390ac5da491d2e9e02395",
    "color-computed-rgb.html": "cc7324d457c0f264c067edbc764e934cc614c7f28c6460220a1a7e56ff30ea6e",
}
RECORD = re.compile(r'^\s*\[("(?:[^"\\]|\\.)*"), ("(?:[^"\\]|\\.)*")', re.M)
DECL = re.compile(r"rgba?\([\s0-9.eE+%,/\-]+\)", re.I | re.ASCII)
RGB = re.compile(r"rgb\((\d+), (\d+), (\d+)\)")
AUTHORED = {
    "rgb(101%,50%,-2%)": (255, 128, 0),
    "RGBA(10% 127.5 0e2 / 2)": (26, 128, 0),
    "rgb(128 50 0/100%)": (128, 50, 0),
    "rgb(+3e1 2e+1 2.55e2)": (30, 20, 255),
    "rgba(255, 1, 2, 1)": (255, 1, 2),
}


def extract(folder):
    values, classified = {}, {}
    for name, pin in PINS.items():
        data = (folder / name).read_bytes()
        if sha256(data).hexdigest() != pin:
            raise ValueError(f"Wrong WPT input: {name}")
        stats = Counter()
        for parts in RECORD.findall(data.decode()):
            css, expected = map(json.loads, parts)
            rgb = RGB.fullmatch(expected)
            if rgb is None or not DECL.fullmatch(css):
                stats["outside_opaque_numeric_grammar"] += 1
                continue
            stats["eligible"] += 1
            rgb = tuple(map(int, rgb.groups()))
            info = values.setdefault(css, {"expected":rgb, "origins":[]})
            if info["expected"] != rgb:
                raise ValueError(f"Conflicting WPT expectation: {css}")
            info["origins"].append(name)
        classified[name] = dict(stats)
    return values, classified


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("wpt-folder", "before", "after", "chromium", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    a = p.parse_args()
    data, classified = extract(a.wpt_folder)
    for css, rgb in AUTHORED.items():
        if css in data:
            raise ValueError("Authored controls cannot be counted as WPT")
        data[css] = {"expected":rgb, "origins":["authored_control"]}
    exe, version, digest = chromium_identity(a.chromium, "158.0.8127.107")
    actual = browser(exe, data)
    before, after = a.before.resolve(strict=True), a.after.resolve(strict=True)

    def probe(item):
        css, info = item
        expected = info["expected"]
        return {"css":css, **info, "chromium":actual[css],
                "before":native(before, css, expected), "after":native(after, css, expected)}

    with ThreadPoolExecutor(max_workers=4) as pool:
        rows = list(pool.map(probe, data.items()))
    def summarize(subset):
        counts = {side:dict(Counter(x[side]["status"] for x in subset)) for side in ("before", "after")}
        return {"total":len(subset), **counts, "chromium_matches":sum(x["chromium"] == x["expected"] for x in subset)}
    counts = {"pinned_data":summarize([r for r in rows if r["origins"]!=["authored_control"]]),
              "authored":summarize([r for r in rows if r["origins"]==["authored_control"]])}
    a.output.write_text(json.dumps({"scope":"Derived RGB values only; upstream scripts not executed; deduplicated by input CSS.",
                                    "pins":PINS, "chromium":{"version":version,"sha256":digest},
                                    "source_record_dispositions":classified, "counts":counts, "results":rows},
                                   indent=2)+"\n")
    print(counts, classified)
    return int(any(r["chromium"] != r["expected"] or r["after"]["status"] != "pass" for r in rows))

if __name__ == "__main__":
    raise SystemExit(main())
