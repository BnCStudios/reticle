#!/usr/bin/env python3
"""Merge standard retention and four independently replayed historical roles."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
from rect_only import METHOD, URLS, common_row

def digest(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()

def read(p):
    raw = p.read_bytes()
    return json.loads(gzip.decompress(raw) if p.suffix == ".gz" else raw)

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("archive", "standard", "renderer", "rect", "math", "canonical", "symbols", "output"):
        p.add_argument("--" + key, type=Path, required=True)
    a = p.parse_args()
    oldledger = a.archive / "release-css-progress.json"
    ledger = read(oldledger)
    v59=read(a.archive.parent/"goal-css59/release-css-progress.json")
    v63path=a.archive.parent/"goal-css63/release-css-progress.json"
    v63=read(v63path)
    v62path=a.archive.parent/"goal-css62/release-css-progress.json"
    v62=read(v62path)
    v61path=a.archive.parent/"goal-css61/release-css-progress.json"
    v61=read(v61path)
    v60path=a.archive.parent/"goal-css60/release-css-progress.json"
    v60=read(v60path)
    assert digest(oldledger)=="cf995aa75b62611ffacd2dd6498955c6e3a375123b7a58525eaaceb7a356a6d7"
    assert digest(v63path)==ledger["proof_sha256"]["v63-ledger"]
    assert digest(v62path)==v63["proof_sha256"]["v62-ledger"]
    assert digest(v61path)==v62["proof_sha256"]["v61-ledger"]
    assert digest(v60path)==v61["proof_sha256"]["v60-ledger"]
    assert digest(a.archive.parent/"goal-css59/release-css-progress.json")==v60["proof_sha256"]["v59-ledger"]
    renderer = digest(a.renderer)
    doc = read(a.standard)
    revision, chrome = ledger["revision"], ledger["chromium_sha256"]
    assert ledger["verified"] == 2459 and ledger["denominator"] == 40514
    assert not doc.get("diagnostic_only") and doc.get("score") is not False
    assert doc["population"] == doc["retained"] == len(doc["results"]) == 1633 and not doc["lost_ids"]
    assert doc["native_sha256"] == renderer and doc["base_ledger_sha256"] == digest(oldledger)
    assert doc["revision"] == revision and doc["chromium_sha256"] == chrome and doc["denominator"] == 40514
    seen = {r["url"] for r in doc["results"] if r["retained"] and any(x["native"]["status"] == "pass" for x in r["attempts"])}
    assert len(seen) == 1633 and seen <= set(ledger["verified_urls"])
    can = "/css/css-fonts/cluster-matching-canonical-equivalence-001.html"
    roles = (("rect-only", "rect-only-proof.json.gz", a.rect, 8),
             ("math-fallback", "math-fallback.json.gz", a.math, 19),
             ("canonical-ahem", "canonical-ahem.json", a.canonical, 1),
             ("symbols-fallback", "symbols-fallback.json.gz", a.symbols, 7))
    for role, oldname, path, count in roles:
        archive = a.archive / oldname
        key="historical-"+role
        assert digest(archive) == ledger["proof_sha256"][key]
        before, current = read(archive), read(path)
        for report, expected in ((before, ledger["integrated_renderer_sha256"]), (current, renderer)):
            assert report.get("native_sha256", report.get("renderer_sha256")) == expected
            assert report.get("revision", report.get("wpt_revision")) == revision
            assert report["chromium_sha256"] == chrome
        ids = set((v60 if role=="symbols-fallback" else v59)["added_by_lane"][role])
        assert len(ids) == count and ids.isdisjoint(seen)
        assert ids == set(before["new_verified_ids"]) == set(current["new_verified_ids"])
        get = lambda report: [report["stock_result"]] if role == "canonical-ahem" else report["results"]
        originals = {r["url"]: r for r in get(before) if r["url"] in ids}
        rows = {r["url"]: r for r in get(current) if r["url"] in ids}
        assert set(rows) == set(originals) == ids
        for id, r in rows.items():
            old = originals[id]
            fields = ("test", "reference", "operator", *(s+sfx for s in ("test", "reference")
                      for sfx in ("_blob", "_sha256", "_mime", "_ahem")))
            assert all(r[k] == old[k] for k in fields) and r["operator"] == "=="
            assert r["native"]["status"] == r["chromium"]["status"] == "pass"
            if role == "rect-only":
                assert ids == URLS and current["rect_only_method"] == METHOD
                assert r["rect_only_role"]["method"] == METHOD
                assert r["rect_only_role"]["sources"] == old["rect_only_role"]["sources"]
                assert r["rect_only_role"]["equal_rgb_sha256"] == common_row(r) == common_row(old)
            elif role == "math-fallback":
                pin = "8242bd1e55368b27e32455260754cf9aa58f3ad7ea80664b66c21f1b09910d6c"
                assert current["math_sha256"] == before["math_sha256"] == pin and r["scalar"] == old["scalar"]
                assert current["prior_ledger_sha256"] == before["prior_ledger_sha256"] == v59["proof_sha256"]["v58-ledger"]
                assert r["with_fallback"] == old["with_fallback"]
                assert all(v == {"state": "drawn", "typography": "trusted-noto-math-punctuation-fallback-unhinted/1"}
                           for v in r["with_fallback"].values())
            elif role == "symbols-fallback":
                pin="876598db5f1e3bef2bc77c4d94c5b0d5d2c1620be4878a06f18fb5434e331688"
                assert current["symbols2_sha256"]==before["symbols2_sha256"]==pin
                assert current["prior_ledger_sha256"]==before["prior_ledger_sha256"]==v60["proof_sha256"]["v59-ledger"]
                assert r["scalar"]==old["scalar"] and r["glyph_id"]==old["glyph_id"]
                expected={"U+2769":94,"U+276B":90,"U+276D":96,"U+276F":86,"U+2771":85,"U+2773":88,"U+2775":95}
                assert r["glyph_id"]==expected[r["scalar"]]
                assert r["with_fallback"]==old["with_fallback"]
                assert all(v=={"state":"drawn","typography":"trusted-noto-symbols2-punctuation-fallback-unhinted/1",
                    "fallback_outline_ids":[r["glyph_id"]]*2} for v in r["with_fallback"].values())
            else:
                assert ids == {can} and r["native_typography"] == old["native_typography"]
                for field in ("pinned_ahem_outline_by_side","pinned_ahem_glyph_ids_by_side"):
                    assert r["native"][field] == old["native"][field]
                for side in ("test", "reference"):
                    assert r["chromium"]["ahem_stylesheet_requested_by_side"][side]
                    assert r["chromium"]["font_requested_by_side"][side]
            for side in ("test","reference"):
                assert r["chromium"][side+"_rgb_sha256"] == old["chromium"][side+"_rgb_sha256"]
            doc["results"].append({"url": id, "retained": True, "attempts": [{
                "lane": ("v60-" if role=="symbols-fallback" else "v59-")+role, "native": r["native"], "operator": r["operator"],
                "reference": r["reference"], "test_git_blob": r["test_blob"],
                "reference_git_blob": r["reference_blob"]}]})
        seen |= ids
    assert len(seen) == len(doc["results"]) == 1668
    doc["population"] = doc["retained"] = len(seen)
    doc["results"].sort(key=lambda r: r["url"])
    doc["special_proof_sha256"] = {role: digest(path) for role, _, path, _ in roles}
    doc["standard_proof_sha256"] = digest(a.standard)
    a.output.write_bytes(gzip.compress((json.dumps(doc,sort_keys=True,separators=(",",":"))+"\n").encode(),mtime=0))
    print("1,668 exact historical render IDs retained (1,633 standard, 35 specialized)")

if __name__ == "__main__":
    main()
