#!/usr/bin/env python3
"""Seal fresh CSS WPT wins against exact v63 predecessor and probe/renderer bytes."""
from __future__ import annotations

import argparse
from collections import Counter
import gzip
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import re
import rect_only
import sys

DENOMINATOR = 40514
PREVIOUS = 2428
RENDER_PREVIOUS = 1637
VALUE_PREVIOUS = {"specified": 574, "computed": 189, "color": 27}
PHYSICAL = "/css/css-values/absolute-length-units-001.html"
NAME = re.compile(r"^[a-z][a-z0-9_-]{0,40}$")


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def read(path):
    raw = path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix == ".gz" else raw)


def ensure(condition, message):
    if not condition:
        raise ValueError(message)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("workspace", "release", "renderer", "specified", "computed", "color",
                 "physical-probe", "previous-ledger", "render-retention", "cssom-retention", "physical-retention", "output"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--historical-special", nargs=4, metavar=("RECT","MATH","CANONICAL","SYMBOLS"), required=True, type=Path)
    parser.add_argument("--canonical-reftest",type=Path,help="Closed one-original Ahem equivalent-cluster proof")
    parser.add_argument("--wide-selector",nargs=2,type=Path,metavar=("PROVENANCE","IDS"))
    parser.add_argument("--symbols-reftests",type=Path,help="Exact stock Symbols 2 punctuation proof")
    parser.add_argument("--math-reftests",type=Path,help="Independent exact stock Noto Math punctuation proof")
    parser.add_argument("--render", nargs=2, action="append", default=[], metavar=("LANE", "PROOF"))
    parser.add_argument("--cssom", nargs=3, action="append", default=[], metavar=("LANE", "KIND", "PROOF"))
    a = parser.parse_args()

    retained_release = a.release / "zig-browser-compliance-v5/standards"
    retained_ledger = a.previous_ledger
    base = read(retained_ledger)
    ensure(digest(retained_ledger)=="1d1a3159b51b7e6a30743405c504a101adfbb0d8e3d2c43eceb3f3a2747c874f","not the sealed v63 predecessor bytes")
    previous = set(base["verified_urls"])
    ensure(base["verified"] == len(previous) == PREVIOUS and base["denominator"] == DENOMINATOR, "not exact v63 ledger")
    loader = importlib.util.spec_from_file_location("census", retained_release / "goal-css56/original-census.py")
    module = importlib.util.module_from_spec(loader)
    loader.loader.exec_module(module)
    x = module.load_helpers(a.workspace)
    w, m = x.wpt, x.m
    ref, revision = base["chromium_sha256"], base["revision"]
    ensure(ref == m.helper.CHROME_SHA and digest(m.CHROME) == ref and revision == w.REVISION, "not pinned Chromium/WPT")
    ensure(digest(m.INVENTORY) == base["inventory_sha256"], "inventory drift")
    blobs = w.git_blobs(m.GIT)
    inv = m.helper.pin(m.INVENTORY, blobs)
    kind = {r["path"]: r["type"] for r in inv["files"]}
    sys.path.insert(0, str(m.SOURCE/"tools"))
    import localpaths  # noqa: F401
    from manifest.sourcefile import SourceFile

    binary_flags = {"renderer": a.renderer, "specified": a.specified, "computed": a.computed,
                    "color": a.color, "physical_probe": a.physical_probe}
    binary_pins = {k: digest(p) for k, p in binary_flags.items()}
    proof_pins = {"v63-ledger": digest(retained_ledger)}

    def record(name, path):
        ensure(NAME.fullmatch(name) and name not in proof_pins, f"duplicate or invalid lane: {name}")
        p = Path(path)
        proof_pins[name] = digest(p)
        return read(p)

    def row_pins(row, *, test_type="testharness", test_id=None, test_blob=None, test_sha=None):
        path = w.source_path(test_id)
        ensure(kind.get(path)==test_type, f"unrecognized {test_type} ID: {test_id}")
        if row and "path" in row:
            ensure(row["path"] == path, f"source path mismatch: {test_id}")
        pin = blobs[path]
        raw = w.verified_bytes(m.SOURCE / path, pin)
        ensure(pin[1] == test_blob and sha256(raw).hexdigest() == test_sha, f"source digest mismatch: {test_id}")
        ty, entries = SourceFile(str(m.SOURCE), path, "/", hash=pin[1], contents=raw).manifest_items()
        official = [entry for entry in entries if entry.url == test_id]
        ensure(ty == test_type and len(official) == 1, f"not an original variant: {test_id}")
        return official[0]

    def metadata(q, name):
        ensure(q.get("revision", q.get("wpt_revision")) == revision and q.get("denominator", q.get("population")) == DENOMINATOR, f"wrong WPT pin/scope: {name}")
        ensure(q.get("chromium_sha256", q.get("chromium_reference_sha256", q.get("fresh_chromium_sha256")))==ref, f"wrong Chromium pin: {name}")
        ensure(q.get("inventory_sha256", base["inventory_sha256"])==base["inventory_sha256"], f"wrong inventory pin: {name}")

    render_ids = {v for v in previous if kind.get(w.source_path(v)) == "reftest"}
    render = record("render-retention", a.render_retention)
    metadata(render, "render-retention")
    ensure(not render.get("diagnostic_only") and render.get("score") is not False, "diagnostic render retention is not sealable")
    ensure(render["native_sha256"] == binary_pins["renderer"], "retention renderer differs from final")
    ensure(render["base_ledger_sha256"] == proof_pins["v63-ledger"], "render retention used another base")
    for role, path in zip(("rect-only","math-fallback","canonical-ahem","symbols-fallback"), a.historical_special, strict=True):
        record("historical-"+role,path)
        ensure(proof_pins["historical-"+role]==render["special_proof_sha256"][role],
             f"historical replay proof missing or changed: {role}")
    rows = render["results"]
    observed = {r["url"] for r in rows if r["retained"] and any(p["native"]["status"]=="pass" for p in r["attempts"])}
    ensure(len(observed) == len(rows) == RENDER_PREVIOUS == render["retained"] and observed == render_ids and not render["lost_ids"], "old rendered CSS relation missing")
    retained = observed

    values = record("cssom-retention", a.cssom_retention)
    metadata(values, "cssom-retention")
    for name, total in VALUE_PREVIOUS.items():
        block = values[name]
        ensure(block["native_sha256"] == binary_pins[name], f"stale {name} retention probe")
        rows = block["results"]
        ids = {r["id"] for r in rows if r["passed"]}
        ensure(len(ids) == len(rows) == total == block["retained"] and not block["lost"], f"lost old {name} assertion")
        ensure(not ids & retained, f"overlapping/misclassified historical {name} coverage")
        ensure(all(kind.get(w.source_path(i)) == "testharness" for i in ids), f"not pinned {name} testharness IDs")
        retained |= ids

    physical = record("physical-retention", a.physical_retention)
    metadata(physical, "physical-retention")
    ensure(physical["candidate_sha256"] == binary_pins["physical_probe"], "stale physical units probe")
    ensure(physical["verified_ids"] == [PHYSICAL] and physical["url"] == PHYSICAL and PHYSICAL not in retained, "physical units predecessor missing or duplicated")
    row_pins(None, test_id=PHYSICAL, test_blob=physical["original_git_blob"], test_sha=physical["original_sha256"])
    chrome = physical["chromium"]
    new = physical["new_native"]
    ensure(chrome["status"]=="match" and chrome["harness_status"]==0 and chrome["complete_names"] and chrome["all_requests_expected"], "physical reference not verified")
    ensure(new["status"]=="pass" and new["complete"] and len(new["observations"])==len(chrome["tests"])==7, "physical units observations incomplete")
    ensure({t["name"] for t in chrome["tests"] if t["status"]==0}==new["observations"].keys(), "physical assertion identities don't match")
    retained.add(PHYSICAL)
    ensure(retained == previous, "historical ledger identities changed")

    if a.wide_selector:
        source, ids_path=a.wide_selector
        selector=record("wide-selector",source)
        record_ids=ids_path.read_text().splitlines()
        proof_pins["wide-selector-ids"]=digest(ids_path)
        ensure(selector["score"] is False and selector["diagnostic_only"]
            and selector["candidate_renderer_sha256"]==binary_pins["renderer"]
            and selector["diagnostic_renderer_sha256"]!=binary_pins["renderer"]
            and selector["selected_url_list_sha256"]==proof_pins["wide-selector-ids"]
            and selector["diagnostic_originals_admitted"]==len(record_ids)==len(set(record_ids)),
            "invalid diagnostic candidate roster")
    proofs = {}
    rendering=[]
    if a.math_reftests:rendering.append(("math-fallback",str(a.math_reftests)))
    if a.canonical_reftest:rendering.append(("canonical-ahem",str(a.canonical_reftest)))
    if a.symbols_reftests:rendering.append(("symbols-fallback",str(a.symbols_reftests)))
    rendering.extend(a.render)
    for lane, path in rendering:
        report = record(lane, path)
        canon_lane=bool(a.canonical_reftest and lane=="canonical-ahem" and Path(path)==a.canonical_reftest)
        if canon_lane:
            stock=report["stock_result"]
            expected="/css/css-fonts/cluster-matching-canonical-equivalence-001.html"
            ensure(stock["url"]==expected and report["new_verified_ids"]==[expected] and stock["operator"]=="==",
                   "canonical fallback proof escaped its single unchanged original")
            ensure(stock["test_ahem"] and stock["reference_ahem"]
                   and stock["native_typography"]["test"]=="trusted-ahem-canonical-cluster-unhinted/1"
                   and stock["native_typography"]["reference"]=="trusted-noto-latin-unhinted/1",
                   "unattested canonical test or plain reference mode")
            for side in ("test","reference"):
                ensure(stock["chromium"]["ahem_stylesheet_requested_by_side"][side]
                       and stock["chromium"]["font_requested_by_side"][side]
                       and stock["native"]["pinned_ahem_outline_by_side"][side], "canonical side lacked actual pinned Ahem")
            glyphs=[stock["native"]["pinned_ahem_glyph_ids_by_side"][side] for side in ("test","reference")]
            ensure(glyphs[0]==glyphs[1]==["105","106","110","111","112","113","114","117","122","126"],
                   "canonical case changed its actual pinned Ahem outline IDs")
            report=dict(report,denominator=40514,native_sha256=report["renderer_sha256"],results=[stock],strict_ahem_role=True)
        math_lane=bool(a.math_reftests and lane=="math-fallback" and Path(path)==a.math_reftests)
        if math_lane:
            import unicodedata as ud
            from fontTools.ttLib import TTFont
            regular_path=Path("/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf")
            math_path=Path("/usr/share/fonts/truetype/noto/NotoSansMath-Regular.ttf")
            ensure(digest(regular_path)=="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
                   and digest(math_path)==report["math_sha256"]=="8242bd1e55368b27e32455260754cf9aa58f3ad7ea80664b66c21f1b09910d6c"
                   and ud.unidata_version=="15.0.0", "wrong Math/Regular/Unicode pin")
            ensure(report["prior_ledger_sha256"]==proof_pins["v63-ledger"],"Math proof scoped to another ledger")
            primary_map=TTFont(regular_path).getBestCmap()
            math_map=TTFont(math_path).getBestCmap()
            ensure(len(report["results"])==19 and len(report["new_verified_ids"])==19, "incomplete original Math cohort")
            report=dict(report,denominator=40514,native_sha256=report["renderer_sha256"])

        symbols_lane=bool(a.symbols_reftests and lane=="symbols-fallback" and Path(path)==a.symbols_reftests)
        if symbols_lane:
            import unicodedata as ud
            from fontTools.ttLib import TTFont
            pth=Path("/usr/share/fonts/truetype/noto")
            regular_path=pth/"NotoSans-Regular.ttf"
            symbols=pth/"NotoSansSymbols2-Regular.ttf"
            ensure(digest(regular_path)=="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
              and digest(symbols)==report["symbols2_sha256"]=="876598db5f1e3bef2bc77c4d94c5b0d5d2c1620be4878a06f18fb5434e331688"
              and ud.unidata_version=="15.0.0", "wrong Symbols 2/Regular/Unicode pin")
            ensure(report["prior_ledger_sha256"]==proof_pins["v63-ledger"],"Symbols 2 proof scoped to another ledger")
            primary_map=TTFont(regular_path).getBestCmap()
            symbols_font=TTFont(symbols)
            symbols_map=symbols_font.getBestCmap()
            ensure(len(report["results"])==7 and set(report["new_verified_ids"])==
               {f"/css/CSS2/selectors/first-letter-punctuation-{n:03}.xht" for n in range(12,19)},
               "incomplete Symbols 2 original roster")
            report=dict(report,denominator=40514,native_sha256=report["renderer_sha256"])

        q = report.get("official", report)
        if "prior_sha256" in q:
            ensure(q["prior_sha256"] == proof_pins["v63-ledger"], f"wrong predecessor for new render lane: {lane}")
        metadata({**report, **q}, lane)
        ensure(report["native_sha256"] == binary_pins["renderer"], f"stale final renderer in {lane}")
        accepted = set(q["new_verified_ids"])
        if lane=="wide" and a.wide_selector:
            ensure(q.get("requested_exact_ids_sha256")==proof_pins["wide-selector-ids"]
                and q["total_cases"]==len(record_ids) and accepted<=set(record_ids),
                "wide evidence not freshly measured over selected original roster")
        ensure(len(accepted) == len(q["new_verified_ids"]), f"duplicate IDs within {lane}")
        rows = {r["url"]: r for r in q["results"] if r["url"] in accepted}
        ensure(len(rows)==len(accepted), f"missing original pair proof in {lane}")
        rect_lane=report.get("rect_only_method") is not None
        if rect_lane:
            ensure(report["rect_only_method"]==rect_only.METHOD and accepted==rect_only.URLS
                and not report.get("strict_ahem_role") and report.get("profile_plain_noto")
                and not report.get("profile_ahem_bold"), f"unrecognized rectangle-scope proof: {lane}")
        for id, r in rows.items():
            ensure(r["test"] == w.source_path(id), f"test URL/path mismatch: {id}")
            ensure(r["operator"] in {"==", "!="}, f"unknown relation: {id}")
            ensure(r["native"]["status"]==r["chromium"]["status"]=="pass", f"engines did not agree with upstream: {id}")
            for side in ("native","chromium"):
                v = r[side]
                ensure((v["different_pixels"]==0) == (r["operator"]=="=="), f"wrong raster relation: {id}")
                ensure(all(re.fullmatch(r"[0-9a-f]{64}", v[s+"_rgb_sha256"]) for s in ("test","reference")), f"missing real raster digest: {id}")
            if any(r.get(s+"_ahem",False) for s in ("test","reference")) and not rect_lane:
                ensure(r["chromium"].get("font_requested",r["chromium"].get("font_actually_requested",False)),
                       f"linked Ahem did not fetch pinned font: {id}")
            if lane!="wide" and report.get("requested_exact_ids_sha256") and any(r[s+"_ahem"] for s in ("test","reference")):
                ensure(all(r["native"]["pinned_ahem_outline_by_side"][s]
                       and r["chromium"]["font_requested_by_side"][s]
                       and r["chromium"]["ahem_stylesheet_requested_by_side"][s]
                       for s in ("test","reference") if r[s+"_ahem"]),
                       f"targeted Ahem has no actual per-endpoint stock resource/glyph: {id}")
            if report.get("strict_ahem_role"):
                ensure(any(r[s+"_ahem"] for s in ("test","reference")), f"strict Ahem case has no original Ahem endpoint: {id}")
                ensure(all(r["native"]["pinned_ahem_outline_by_side"][s] and r["chromium"]["font_requested_by_side"][s]
                      for s in ("test","reference") if r[s+"_ahem"]), f"unproved exact Ahem endpoint role: {id}")
            if any(r[x].get("proof")=="four_way_opaque_chromatic_equality" for x in ("native","chromium")):
                n,c = r["native"],r["chromium"]
                rgba = n.get("solid_rgba")
                ensure(r["operator"]=="==" and not r["metadata"] and len(rgba)==4 and
                       all(type(x) is int and 0<=x<=255 for x in rgba) and rgba[3]==255 and max(rgba[:3])-min(rgba[:3])>=32 and
                       rgba==c.get("solid_rgba"), f"invalid chromatic witness: {id}")
                frozen = sha256(bytes(rgba[:3])*(w.WIDTH*w.HEIGHT)).hexdigest()
                for proof in (n,c):
                    ensure(proof["proof"]=="four_way_opaque_chromatic_equality" and proof["viewport"]==[w.WIDTH,w.HEIGHT]
                           and all(proof[k+"_rgb_sha256"]==frozen for k in ("test","reference")), f"solid viewport proof mismatch: {id}")
            item = row_pins(r, test_type="reftest", test_id=id, test_blob=r["test_blob"], test_sha=r["test_sha256"])
            # This lane only scores one exact relation, never a cherry-picked edge
            # from an untested reference graph.
            refs = list(item.references)
            ensure(len(refs)==1 and w.source_path(refs[0][0])==r["reference"] and refs[0][1]==r["operator"], f"upstream graph mismatch: {id}")
            ensure(kind[r["reference"]]=="support", f"not a leaf support reference: {id}")
            ref_pin = blobs[r["reference"]]
            ref_raw = w.verified_bytes(m.SOURCE/r["reference"], ref_pin)
            ensure(ref_pin[1]==r["reference_blob"] and sha256(ref_raw).hexdigest()==r["reference_sha256"], f"reference digest mismatch: {id}")
            if math_lane:
                ensure(re.fullmatch(r"/css/CSS2/selectors/first-letter-punctuation-\d{3}\.xht",id)
                    and r["operator"]=="==" and r["test_mime"]==r["reference_mime"]=="application/xhtml+xml"
                    and not r["test_ahem"] and not r["reference_ahem"], f"Math proof escaped its closed scope: {id}")
                raw=w.verified_bytes(m.SOURCE/r["test"],blobs[r["test"]])
                match=re.search(rb"<div>&#x([0-9A-Fa-f]+);T",raw)
                ensure(match is not None, f"unattested Math scalar: {id}")
                code=int(match[1],16);ch=chr(code)
                ensure(r["scalar"]==f"U+{code:04X}" and code not in primary_map and code in math_map
                      and ud.category(ch).startswith("P") and ud.bidirectional(ch) in {"L","ON","CS","ET"},
                      f"wrong/unsupported Math scalar: {id}")
                for side in ("test","reference"):
                    ensure(r["with_fallback"][side]=={"state":"drawn","typography":"trusted-noto-math-punctuation-fallback-unhinted/1"}
                        and r["without_fallback"][side]["state"]=="refused_atomically",
                        f"Math fallback not actually required on {side}: {id}")
            if symbols_lane:
                ensure(r["operator"]=="==" and r["test_mime"]==r["reference_mime"]=="application/xhtml+xml"
                    and not r["test_ahem"] and not r["reference_ahem"],f"Symbols proof escaped closed scope: {id}")
                raw=w.verified_bytes(m.SOURCE/r["test"],blobs[r["test"]])
                match=re.search(rb"<div>&#x([0-9A-Fa-f]+);T",raw)
                ensure(match is not None,f"unattested Symbols 2 scalar: {id}")
                code=int(match[1],16); ch=chr(code)
                ensure(r["scalar"]==f"U+{code:04X}" and code not in primary_map and code in symbols_map
                    and ud.category(ch)=="Pe" and ud.bidirectional(ch)=="ON",f"invalid Symbols 2 scalar: {id}")
                glyph=symbols_font.getGlyphID(symbols_map[code])
                expected_glyphs={0x2769:94,0x276B:90,0x276D:96,0x276F:86,0x2771:85,0x2773:88,0x2775:95}
                ensure(r["glyph_id"]==glyph==expected_glyphs.get(code),f"invalid Symbols 2 glyph: {id}")
                for side in ("test","reference"):
                    ensure(r["with_fallback"][side]=={"state":"drawn",
                        "typography":"trusted-noto-symbols2-punctuation-fallback-unhinted/1",
                        "fallback_outline_ids":[glyph,glyph]} and r["without_fallback"][side]["state"]=="refused_atomically",
                        f"unproven Symbols 2 role: {side} {id}")
            if rect_lane:
                ensure(r["rect_only_role"]["method"]==rect_only.METHOD and r["rect_only_role"]["equal_rgb_sha256"]==rect_only.common_row(r),
                       f"rectangle-only RGBA or asset-role mismatch: {id}")
                test_raw=w.verified_bytes(m.SOURCE/r["test"],blobs[r["test"]])
                for side,raw,meta in (("test",test_raw,blobs[r["test"]]),("reference",ref_raw,ref_pin)):
                    row=r["rect_only_role"]["sources"][side]
                    shape=rect_only.source_check(raw)
                    ensure(all(row[k]==v for k,v in shape.items()) and row["git_blob"]==meta[1]
                           and row["native_no_ink"] and row["native_no_actions"], f"font demand not excluded for {side}: {id}")
            extras = item.to_json()[-1]
            if extras:
                from_census = bool(report.get("catalog_schema"))
                ensure(from_census and set(extras)=={"fuzzy"} and r["operator"]=="==" and len(extras["fuzzy"])==1
                       and extras["fuzzy"][0][0] is None and all(axis[0]==0 and axis[1]>=0 for axis in extras["fuzzy"][0][1]), f"unproven reference metadata: {id}")
        if report.get("requested_exact_ids_sha256"):
            ensure(q.get("total_cases",len(q["results"]))>=len(accepted),f"targeted comparison population is inconsistent: {lane}")
        proofs[lane] = accepted

    for lane, profile, path in a.cssom:
        report = record(lane, path)
        metadata(report, lane)
        ensure(profile in VALUE_PREVIOUS and report["native_sha256"] == binary_pins[profile], f"stale or unknown {lane} / {profile} probe")
        ids = report.get("new_verified_ids", report.get("new_verified_behavior_ids", report.get("verified_urls")))
        accepted = set(ids)
        ensure(len(accepted) == len(ids), f"duplicate IDs within {lane}")
        rows = {r["id"]: r for r in report["results"] if r["id"] in accepted}
        ensure(len(rows)==len(accepted), f"missing assertion proof in {lane}")
        for id, r in rows.items():
            witness = r.get("fresh_chromium", r.get("chromium"))
            ensure(witness["status"]=="match" and witness["harness_status"]==0 and witness["complete_names"] and witness["all_requests_expected"],
                   f"incomplete live Chromium harness: {id}")
            calls = r["calls"]
            ensure(len(calls)>0 and len(calls)==len(witness["tests"]) and all(t["status"]==0 for t in witness["tests"]), f"missing or failed original assertion: {id}")
            native_key={"specified":"native_complete","computed":"live_complete","color":"paired"}[profile]
            ensure(r.get(native_key) is True, f"incomplete exact {profile} native harness: {id}")
            row_pins(r, test_id=id, test_blob=r["blob"], test_sha=r["sha256"])
        proofs[lane] = accepted

    seen = set(previous)
    lanes = {}
    overlaps = {}
    for lane, ids in proofs.items():
        overlaps[lane] = sorted(ids & seen)
        lanes[lane] = sorted(ids - seen)
        seen |= ids
    new = seen - previous
    ensure(sum(map(len, lanes.values())) == len(new), "nonunique new credits")
    ensure(all(digest(path)==binary_pins[name] for name,path in binary_flags.items()), "binary mutated during seal")
    target = base["target"]
    result = {
        "revision": revision, "denominator": DENOMINATOR, "inventory_sha256": base["inventory_sha256"],
        "chromium_sha256": ref, "integrated_renderer_sha256": binary_pins["renderer"],
        "native_binaries_sha256": binary_pins,
        "previous": PREVIOUS, "retention_replayed": len(retained),
        "verified": len(seen), "pct": 100*len(seen)/DENOMINATOR, "added": len(new),
        "verified_urls": sorted(seen), "added_by_lane": lanes, "overlapping_lanes": overlaps,
        "target": target, "remaining": max(0,target-len(seen)), "longer_term_target": 4052,
        "retention_by_lane": {"render": RENDER_PREVIOUS, "physical": 1, **VALUE_PREVIOUS},
        "proof_sha256": proof_pins,
    }
    a.output.write_text(json.dumps(result, indent=2)+"\n")
    print(f"{len(seen):,}/{DENOMINATOR:,} = {result['pct']:.4f}% ; +{len(new)}, {len(retained)} retained")
    print(dict(Counter({name:len(ids) for name,ids in lanes.items()})))

if __name__=="__main__":
    main()
