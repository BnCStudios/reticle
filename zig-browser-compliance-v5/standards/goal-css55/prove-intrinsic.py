"""Replay authored intrinsic sizing controls and safe unmodified WPT rows."""
import argparse
import concurrent.futures
import importlib.util
import json
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

root = Path.cwd()


def load(path):
    spec = importlib.util.spec_from_file_location(path.stem, path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def authored(tool_dir, native):
    controls = load(tool_dir / "ahem-controls.py")
    h, w, doc = controls.h, controls.w, controls.doc
    profile = h.PROFILE + ("--static-xhtml",) + h.AHEM_FLAGS
    common = "body{width:100px}div{font:20px/20px Ahem;color:green;background:lime}"
    designs = {
        "min_word_width": ("width:min-content", "width:60px", "XX XXX"),
        "max_unwrapped_width": ("width:max-content", "width:100px", "XX XX"),
        "fit_content_between_min_and_max": ("width:fit-content", "width:100px", "XX XXX"),
        "fit_content_max_limit": ("width:fit-content", "width:60px", "X X"),
        "min_stays_unwrapped_for_nowrap": ("width:min-content;white-space:nowrap", "width:80px;white-space:nowrap", "X XX"),
        "pre_width_is_longest_forced_line": ("width:min-content;white-space:pre", "width:60px;white-space:pre", "X\nXXX"),
        "actual_border_box_extras": ("width:min-content;box-sizing:border-box;padding-left:3px;padding-right:7px;border:2px solid green", "width:74px;box-sizing:border-box;padding-left:3px;padding-right:7px;border:2px solid green", "XX XXX"),
        "explicit_numeric_clamp": ("width:min-content;min-width:80px", "width:80px", "XX XXX"),
        "empty_leaf_intrinsic_width": ("width:max-content;padding:0 3px;height:20px", "width:0;padding:0 3px;height:20px", ""),
    }

    results = {}
    original = h.original
    try:
        for key, (test, ref, label) in designs.items():
            pair = [doc(f"{common}div{{{decl}}}", f"<div>{label}</div>") for decl in (test, ref)]
            with TemporaryDirectory(prefix="intrinsic-controls-") as t:
                frames = [w.zig_pixels(native, h.m.RASTER, data, Path(t), str(i), native_args=profile) for i, data in enumerate(pair)]
            errs = [r for r in frames if isinstance(r, dict)]
            row = dict(test=f"controls/{key}.xht", reference=f"controls/{key}-ref.xht",
                       test_mime="application/xhtml+xml", reference_mime="application/xhtml+xml", operator="==")
            h.original = lambda _r, side, _b: pair[side == "reference"]
            h.chromium([row], {})
            results[key] = {"native": {"status": "refused", "errors": errs} if errs else w.pair_status(*frames, "=="),
                            "chromium": row["chromium"]}
    finally:
        h.original = original
    declines = {}
    for k, doc_ in {
        "punctuation_breaks": doc(common + "div{width:min-content}", "<div>AA-BB</div>"),
        "nested_contribution": doc(common + "div{width:max-content}", "<div><section>AA</section></div>"),
        "unsupported_scope": doc(common + "body{width:max-content}", "<div>AA</div>"),
    }.items():
        p = subprocess.run([str(native), "snapshot", "--viewport", "800", "600", *profile], input=doc_, capture_output=True, timeout=12)
        declines[k] = {"status": p.returncode, "atomic": not p.stdout, "diagnostic": p.stderr.decode(errors="replace").strip().splitlines()[0]}
    return {"native_sha256": h.m.digest(native), "chromium_sha256": h.m.helper.CHROME_SHA,
            "authored_only": True, "cases": results, "refusals": declines}


def official(tool_dir, native, prefix):
    patterns = re.compile(rb"(?<![\w-])width\s*:\s*(min-content|max-content|fit-content)(?![\w(-])", re.I)
    evidence = {}
    for runner, ahem in (("original-static-expanded.py", False), ("linked-style-ahem-proof.py", True)):
        h = load(tool_dir / runner)
        if not ahem:
            fonts = Path("/usr/share/fonts/truetype/noto")
            h.PROFILE = (*h.PROFILE, "--font-regular", str(fonts / "NotoSans-Regular.ttf"),
                         "--font-bold", str(fonts / "NotoSans-Bold.ttf"))
        blobs, rows, census, _ = h.enrollment([prefix], 4096)
        prior = set(json.loads(h.m.SEALED.read_text())["verified_urls"])
        rows = [r for r in rows if r["url"] not in prior and patterns.search(h.original(r, "test", blobs))]
        def probe(row):
            outcomes = h.native(native, row, blobs, True)
            row["preflight"] = outcomes
            if all(x == "admitted" for x in outcomes.values()):
                row["native"] = h.native(native, row, blobs, False)
            return row
        with concurrent.futures.ThreadPoolExecutor(2) as workers:
            rows = list(workers.map(probe, rows))
        admitted = [r for r in rows if "native" in r]
        if admitted:
            h.chromium(admitted, blobs)
        wins = []
        for r in admitted:
            n,c=r["native"],r["chromium"]
            if n["status"] != c["status"] or n["status"] != "pass":
                continue
            if ahem and not (c["font_actually_requested"] or (c["pinned_stylesheet_response_verified"] and not any(n["uses_pinned_ahem_outlines"].values()))):
                continue
            wins.append(r["url"])
        evidence["ahem" if ahem else "standalone"] = {"enrollment":census, "width_keyword_selected": len(rows),
                           "native_admitted":len(admitted),"new_verified_ids":sorted(wins),"results":rows}
        print({k: v for k, v in list(evidence.values())[-1].items() if k != "results"}, flush=True)
    return dict(revision=h.wpt.REVISION, denominator=40514, chromium_sha256=h.m.helper.CHROME_SHA,
                native_sha256=h.m.digest(native), original_mimes=True, evidence=evidence)


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--native", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    p.add_argument("--tools", type=Path, required=True)
    p.add_argument("--official", action="store_true")
    p.add_argument("--prefix", default="css/")
    a = p.parse_args()
    candidate = a.native.resolve(strict=True)
    out = official(a.tools, candidate, a.prefix) if a.official else authored(a.tools, candidate)
    a.output.write_text(json.dumps(out, indent=2) + "\n")
    if not a.official:
        print({k:[d["status"] for d in v.values()] for k,v in out["cases"].items()})
        print(out["refusals"])
        raise SystemExit(not all(d["status"]=="pass" for v in out["cases"].values() for d in v.values()))
