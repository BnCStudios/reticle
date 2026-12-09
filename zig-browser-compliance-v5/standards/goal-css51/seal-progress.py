"""Seal final native live paint proofs against the unchanged WPT population."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

HERE=Path(__file__).resolve().parent
def read(p): return json.loads(p.read_bytes())
def digest(p): return sha256(p.read_bytes()).hexdigest()
def paired(d):
    out=set()
    for r in d["results"]:
        if r["paired"]=="both_match_upstream_relationship":
            assert r["zig"]["status"]==r["chromium"]["status"]=="pass"
            out.add(r["url"])
    recorded=d.get("verified_ids",d.get("new_ids"))
    assert len(out)==len(recorded) and out==set(recorded)
    return out
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    previous=read(HERE.parent/"goal-css50/release-css-progress.json")
    reports={n:read(HERE/(n+".json")) for n in ("inset-integrated","radius-integrated","translation-retained","old-render-retained")}
    controls={n:read(HERE/(n+".json")) for n in ("authored-inset-integrated","authored-radius-integrated")}
    suites=(("inset-integrated",8),("radius-integrated",10))
    assert all(len(reports[n]["results"])==count for n,count in suites)
    native=digest(a.native)
    for d in reports.values():
        assert d["revision"]==previous["revision"] and d["denominator"]==previous["denominator"]==40514
        assert d["chromium_sha256"]==previous["chromium_sha256"]
        assert d.get("candidate_sha256",d.get("native_sha256"))==native and not d["lost"]
    for c in controls.values():
        assert c["native_sha256"]==native and c["chromium_sha256"]==previous["chromium_sha256"]
    plain=controls["authored-inset-integrated"]["rows"]
    radius=controls["authored-radius-integrated"]["authored_controls"]
    assert len(plain)==len(radius)==6
    assert all(r["status"]["status"]=="pass" for r in plain)
    assert all(r["status"]=="pass" and not r["interior_failures"] for r in radius.values())
    assert paired(reports["translation-retained"])==set(previous["new_render_ids"])
    legacy=read(HERE.parent/"goal-css45/css-progress-v46.json")
    prior_render={r["url"] for r in reports["old-render-retained"]["retention"] if r["result"]["status"]=="pass"}
    assert prior_render==set(legacy["verified_final_urls"]) and len(prior_render)==191
    original=set(previous["verified_urls"])
    assert len(original)==621 and prior_render|paired(reports["translation-retained"])<=original
    gains={}
    new=set()
    for n in ("inset-integrated","radius-integrated","old-render-retained"):
        ids=paired(reports[n])-original-new
        gains[n]=sorted(ids)
        new.update(ids)
    union=original|new
    out=dict(revision=previous["revision"],chromium_sha256=previous["chromium_sha256"],native_sha256=native,
        denominator=40514,previous=len(original),verified=len(union),added=len(new),pct=100*len(union)/40514,
        target=4052,remaining=4052-len(union),old_render_retained=204,added_by_lane=gains,
        verified_urls=sorted(union),report_sha256={n:digest(HERE/(n+".json")) for n in list(reports)+list(controls)})
    a.output.write_text(json.dumps(out,indent=2)+"\n")
    print({k:v for k,v in out.items() if k!="verified_urls"})
if __name__=="__main__":main()
