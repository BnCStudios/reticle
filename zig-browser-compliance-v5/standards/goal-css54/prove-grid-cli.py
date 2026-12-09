"""Verify Grid used geometry/pixels and original static WPT relations, separately."""
from __future__ import annotations
import argparse
import collections
import concurrent.futures
import hashlib
import importlib.util
import json
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from xml.etree import ElementTree
from playwright.sync_api import sync_playwright
from PIL import Image

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("pinned_css", HERE / "all-static.py")
h = importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
w = h.wpt
PROFILE = ("--certify-static", "--standards-body-flow")
FONT_PROFILE = PROFILE + ("--font-regular", "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf")
DOC = """<!doctype html><style>
body{margin:0} #grid{display:grid;padding:8px 7px 6px 5px;border:4px solid blue;
grid-template-columns:25% minmax(0,1fr);grid-template-rows:20px 30px;gap:6px 4px;background:red}
#b{grid-area:2 / 2;display:block;width:30px;height:20px;padding:0;border:0;background:purple}
#c{width:12px;height:15px;background:black} #d{background:cyan}
</style><div id="grid"><button id="b"></button><div id="c"></div><div id="d"></div></div>"""
CHROME_ARGS = ["--disable-background-networking", "--disable-sync", "--no-first-run",
               "--no-default-browser-check", "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"]


def run(exe, raw, width, profile):
    return subprocess.run([str(exe), "snapshot", "--viewport", str(width), "120", *profile],
                          input=raw.encode(), capture_output=True, timeout=10)


def compare_controls(exe):
    passed = []
    refused = {}
    with sync_playwright() as pw, TemporaryDirectory() as tmp:
        browser = pw.chromium.launch(executable_path=str(h.CHROME), headless=True,
                                     chromium_sandbox=True, args=CHROME_ARGS)
        try:
            for width in (400, 520, 800):
                native = run(exe, DOC, width, PROFILE)
                assert native.returncode == 0, native.stderr
                report = json.loads(native.stdout)
                action, = report["actions"]
                xml = ElementTree.fromstring(report["svg"])
                mark, = [e for e in xml.iter("{http://www.w3.org/2000/svg}rect")
                         if e.get("fill") == "#800080"]
                painted = {field: float(mark.attrib[field]) for field in ("x", "y", "width", "height")}
                assert painted == action["rect"]
                page = browser.new_page(viewport={"width": width, "height": 120}, java_script_enabled=False,
                                        service_workers="block")
                page.route("**/*", lambda route: route.abort())
                page.set_content(DOC)
                reference = page.locator("#b").bounding_box()
                assert reference == painted, (reference, painted)
                png = Path(tmp) / "chrome.png"
                page.screenshot(path=png)
                page.close()
                native_svg = Path(tmp) / "native.svg"
                native_png = Path(tmp) / "native.png"
                native_svg.write_text(report["svg"])
                subprocess.run([str(h.RASTER), str(native_svg), "--export-filename=" + str(native_png)],
                               check=True, capture_output=True, timeout=10)
                def exact_frame(path):
                    with Image.open(path) as im:
                        assert im.size == (width, 120)
                        rgb = im.convert("RGB")
                        return rgb.tobytes(), rgb.getextrema()
                relation = w.pair_status(exact_frame(native_png), exact_frame(png), "==")
                assert relation["status"] == "pass", relation
                passed.append(dict(width=width, painted=painted, action=action, pixels=relation))
        finally:
            browser.close()
    assert len({x["action"]["id"] for x in passed}) == 1
    assert len({x["action"]["rect"]["x"] for x in passed}) == len(passed)
    declines = (
        ("explicit_overlap", "#d{grid-area:2 / 2}"),
        ("implicit_track", "#d{grid-area:9 / 1}"),
        ("dense", "#grid{grid-auto-flow:dense}"),
        ("baseline", "#grid{align-items:baseline}"),
        ("positioned_grid_child", "#b{position:absolute}"),
        ("unsupported_fit_content", "#grid{grid-template-columns:fit-content(50px) 20px}"),
    )
    for name, css in declines:
        observed = run(exe, DOC.replace("</style>", css + "</style>"), 400, PROFILE)
        assert observed.returncode == 1 and not observed.stdout, (name, observed)
        refused[name] = observed.stderr.decode().splitlines()[-1]
    return {"three_exact_full_frames": passed, "atomic_refusals": refused, "counts_toward_wpt": False}


def prove_wpt(exe, jobs, replay_ids=None):
    ledger = json.loads((h.ST / "goal-css53/release-css-progress.json").read_bytes())
    assert len(set(ledger["verified_urls"])) == len(ledger["verified_urls"]) == 1114
    assert h.digest(h.INVENTORY) == h.helper.PIN and h.digest(h.CHROME) == h.helper.CHROME_SHA
    blobs = w.git_blobs(h.GIT)
    inventory = h.helper.pin(h.INVENTORY, blobs)
    rows = [r.copy() for r in inventory["eligible"] if r["test"].startswith("css/css-grid/")]
    assert len(rows) == 633
    census = len(rows)
    if replay_ids is not None:
        rows = [row for row in rows if row["url"] in replay_ids]
        if len(rows) != len(replay_ids) or not rows:
            raise ValueError("replay must be nonempty and inside the pinned Grid inventory")
    sources = {}
    for row in rows:
        for side in ("test", "reference"):
            file = row[side]
            assert blobs[file][1] == row[side + "_blob"]
            if file not in sources:
                data = w.verified_bytes(h.SOURCE / file, blobs[file])
                assert not w.safety(data), file
                sources[file] = data
            row[side + "_sha256"] = hashlib.sha256(sources[file]).hexdigest()
    def preflight(row):
        return {role: h.snapshot(exe, sources[row[role]], FONT_PROFILE)
                for role in ("test", "reference")}
    with concurrent.futures.ThreadPoolExecutor(jobs) as ex:
        for row, statuses in zip(rows, ex.map(preflight, rows), strict=True):
            row["enrolled_profile"] = statuses
    ready = [r for r in rows if set(r["enrolled_profile"].values()) == {"admitted"}]
    original_profile = h.PROFILE["standards"]
    h.PROFILE["standards"] = FONT_PROFILE
    try:
        with concurrent.futures.ThreadPoolExecutor(jobs) as ex:
            for row, proof in zip(ready, ex.map(lambda r: h.png_native(exe, r, sources, "standards"), ready), strict=True):
                row["native"] = proof
        h.reference(ready, sources)
    finally:
        h.PROFILE["standards"] = original_profile
    prior = set(ledger["verified_urls"])
    verified, retained = [], []
    for row in rows:
        if "native" not in row:
            row["outcome"] = "not_admitted"
        else:
            row["outcome"] = "native_" + row["native"]["status"] + "/chromium_" + row["chromium"]["status"]
            if row["native"]["status"] == row["chromium"]["status"] == "pass":
                (retained if row["url"] in prior else verified).append(row["url"])
    return {"revision": w.REVISION, "inventory_sha256": h.helper.PIN, "census": census, "preflight_count": len(rows), "replay_subset": replay_ids is not None,
            "denominator": 40514, "two_engine_compared": len(ready),
            "original_profiles": FONT_PROFILE, "new_verified_ids": sorted(verified),
            "retained_ids": sorted(retained), "previously_counted_ids": sorted(prior.intersection(r["url"] for r in rows)),
            "outcome_counts": collections.Counter(r["outcome"] for r in rows),
            "refusals_by_side": collections.Counter(
                s for row in rows for s in row["enrolled_profile"].values() if s != "admitted"),
            "results": rows}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--controls-only", action="store_true")
    parser.add_argument("--replay-id", action="append", help="Retest identified original variant(s) only.")
    parser.add_argument("--jobs", type=int, default=3)
    args = parser.parse_args()
    exe = args.candidate.resolve(strict=True)
    digest = h.digest(exe)
    result = {"native_sha256": digest, "chromium_sha256": h.helper.CHROME_SHA,
              "authored": compare_controls(exe)}
    if not args.controls_only:
        result["official"] = prove_wpt(exe, args.jobs, None if args.replay_id is None else set(args.replay_id))
        print({k: v for k, v in result["official"].items() if k != "results"})
    assert h.digest(exe) == digest
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(f"Passed three authored Chromium-pixel and action-rectangle controls; wrote {args.output}")


if __name__ == "__main__":
    main()
