"""Recheck exact prior-v54 original static, recovered, font and Grid witnesses."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
ROOT = next(p for p in HERE.parents if (p / "zig-browser-compliance-v5").is_dir())
S = ROOT / "zig-browser-compliance-v5/standards/goal-css54"


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


static = load("expanded_v54", S / "original-static-expanded.py")
ahem = load("linked_v54", S / "linked-style-ahem-proof.py")
grid = load("grid_v54", S / "prove-grid-cli.py")
helper = static.m.helper
wpt = static.wpt


def report(name):
    return json.loads(gzip.decompress((S / (name + ".json.gz")).read_bytes()))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    exe = a.native.resolve(strict=True)
    digest = static.m.digest(exe)
    ledger = json.loads((S / "release-css-progress.json").read_bytes())
    assert ledger["denominator"] == 40514 and ledger["verified"] == 1264
    assert ledger["revision"] == wpt.REVISION and ledger["chromium_sha256"] == helper.CHROME_SHA
    prior = set(ledger["verified_urls"])
    blobs = wpt.git_blobs(static.m.GIT)
    helper.pin(static.m.INVENTORY, blobs)
    todo = []
    for lane in ("static", "recovered", "ahem", "grid"):
        r = report(lane)
        if lane == "grid":
            r = {**r["official"], "chromium_sha256": r["chromium_sha256"],
                 "native_sha256": r["native_sha256"]}
        assert r["revision"] == wpt.REVISION and r["denominator"] == 40514
        assert r["native_sha256"] == ledger["integrated_renderer_sha256"] and r["chromium_sha256"] == helper.CHROME_SHA
        ids = set(r["new_verified_ids"])
        selected = [row for row in r["results"] if row["url"] in ids]
        assert ids <= prior and ids == {row["url"] for row in selected}
        for row in selected:
            assert row["native"]["status"] == row["chromium"]["status"] == "pass"
            todo.append((lane, row))
    assert len(todo) == len({r["url"] for _, r in todo}) == 104

    def replay(job):
        lane, row = job
        try:
            if lane == "grid":
                with TemporaryDirectory(prefix="v55-retain-grid-") as tmp:
                    images = []
                    for side in ("test", "reference"):
                        name = row[side]
                        raw = wpt.verified_bytes(static.m.SOURCE / name, blobs[name])
                        assert blobs[name][1] == row[side + "_blob"] and sha256(raw).hexdigest() == row[side + "_sha256"]
                        images.append(wpt.zig_pixels(exe, static.m.RASTER, raw, Path(tmp), side,
                                                     native_args=grid.FONT_PROFILE))
                    proof = {"status": "refused"} if any(isinstance(i, dict) for i in images) else wpt.pair_status(*images, row["operator"])
            else:
                mod = ahem if lane == "ahem" else static
                proof = mod.native(exe, row, blobs, False)
        except Exception as error:
            proof = {"status": "error", "reason": type(error).__name__}
        return {"id": row["url"], "lane": lane, "native": proof}
    with ThreadPoolExecutor(2) as pool:
        rows = list(pool.map(replay, todo))
    assert static.m.digest(exe) == digest
    lost = [r["id"] for r in rows if r["native"]["status"] != "pass"]
    a.output.write_text(json.dumps(dict(revision=wpt.REVISION, native_sha256=digest,
                                       chromium_sha256=helper.CHROME_SHA, denominator=40514,
                                       retained=len(rows) - len(lost), lost=lost, results=rows), indent=2) + "\n")
    print(f"Retained {len(rows) - len(lost)}/{len(rows)} of the previous checkpoint's original render pairs")
    return int(bool(lost))


if __name__ == "__main__":
    raise SystemExit(main())
