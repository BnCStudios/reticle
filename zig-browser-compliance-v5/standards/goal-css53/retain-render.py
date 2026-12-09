"""Replay every archived native WPT framebuffer relation on the candidate."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import importlib.util
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("render_proof", HERE.parent / "goal-css45/values-reftests.py")
helper = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(helper)
wpt = helper.wpt

def read(path):
    return json.loads(path.read_bytes())

def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for k in ("git-tree", "source", "inventory", "native", "rasterizer", "output"):
        cli.add_argument("--"+k, type=Path, required=True)
    a = cli.parse_args()
    native = a.native.resolve(strict=True)
    rasterizer = a.rasterizer.resolve(strict=True)
    original_hash = sha256(native.read_bytes()).hexdigest()
    blobs = wpt.git_blobs(a.git_tree)
    inventory = helper.pin(a.inventory, blobs)
    wpt.css_references_network = helper.safe_css_comments
    by_url = {r["url"]:r for r in inventory["eligible"]}
    earlier = read(HERE.parent/"goal-css45/css-progress-v46.json")
    assert earlier["denominator"] == 40514
    assert earlier["chromium_sha256"] == helper.CHROME_SHA
    assert earlier["wpt_revision"] == wpt.REVISION
    profiles = {}
    for url in earlier["verified_final_urls"]:
        by_url[url] = earlier["proof_by_url"][url]
        profiles[url] = sorted({tuple(step["profile"]) for step in earlier["proof_by_url"][url]["attempts"]
                                if not step["historical"] and step["native_sha256"]==earlier["native_sha256"]})
        assert profiles[url]
    for filename in ("goal-css50/translation-integrated.json", "goal-css51/inset-integrated.json",
                     "goal-css51/radius-integrated.json"):
        report = read(HERE.parent/filename)
        assert report["revision"] == wpt.REVISION and report["chromium_sha256"] == helper.CHROME_SHA
        for url in report["verified_ids"]:
            assert url not in profiles
            by_url[url] = next(r for r in report["results"] if r["url"] == url)
            profiles[url] = [tuple(report["profile"])]
    latest = read(HERE.parent/"goal-css52/layout-exact.json")
    assert latest["revision"] == wpt.REVISION and latest["chromium_sha256"] == helper.CHROME_SHA
    for url in latest["verified_ids"]:
        assert url not in profiles
        by_url[url] = next(r for r in latest["results"] if r["url"] == url)
        assert by_url[url]["chromium"]["status"] == "pass"
        profiles[url] = [tuple(latest["sample_profile"])]
    assert len(profiles) == 212
    def recheck(item):
        url, confirmed_profiles = item
        rec = by_url[url]
        sides = []
        for side in ("test", "reference"):
            path = rec[side]
            assert blobs[path][1] == rec[side+"_blob"]
            raw = wpt.verified_bytes(a.source/path, blobs[path])
            assert not wpt.safety(raw)
            if side+"_sha256" in rec:
                assert sha256(raw).hexdigest() == rec[side+"_sha256"]
            sides.append(raw)
        attempts = []
        for profile in confirmed_profiles:
            pictures = [helper.native_snapshot(native, rasterizer, r, profile) for r in sides]
            status = ({"status":"unsupported","refusals":[p for p in pictures if isinstance(p,dict)]}
                      if any(isinstance(x,dict) for x in pictures) else wpt.pair_status(*pictures, rec["operator"]))
            attempts.append(dict(profile=profile, result=status))
        return dict(url=url, test_blob=rec["test_blob"], reference_blob=rec["reference_blob"], attempts=attempts,
                    retained=any(x["result"]["status"]=="pass" for x in attempts))
    with ThreadPoolExecutor(max_workers=3) as pool:
        rows = list(pool.map(recheck, sorted(profiles.items())))
    loss = [r["url"] for r in rows if not r["retained"]]
    assert sha256(native.read_bytes()).hexdigest() == original_hash
    result = dict(revision=wpt.REVISION, chromium_sha256=helper.CHROME_SHA, native_sha256=original_hash,
                  denominator=40514, retained=len(rows)-len(loss), lost=loss, results=rows)
    wpt.write_json(a.output,result)
    print(f"Native retained: {result['retained']}/{len(rows)}; lost: {loss}", flush=True)
    return int(bool(loss))

if __name__=="__main__":
    raise SystemExit(main())
