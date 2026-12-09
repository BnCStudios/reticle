"""Account for new painted WPT variants without changing historical totals."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

HERE=Path(__file__).resolve().parent
def read(p): return json.loads(p.read_bytes())
def hash_of(p): return sha256(p.read_bytes()).hexdigest()
def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("margins","translations","native","output"):p.add_argument("--"+k,required=True,type=Path)
    a=p.parse_args()
    old=read(HERE.parent/"goal-css49/release-css-progress.json")
    legacy=read(HERE.parent/"goal-css45/css-progress-v46.json")
    margin=read(a.margins)
    transform=read(a.translations)
    assert old["verified"]==608
    assert old["revision"]==margin["revision"]==transform["revision"]
    assert old["denominator"]==margin["denominator"]==transform["denominator"]==40514
    assert old["chromium_sha256"]==margin["chromium_sha256"]==transform["chromium_sha256"]
    assert margin["native_sha256"]==transform["candidate_sha256"]==hash_of(a.native)
    assert not (margin["lost"] or transform["lost"])
    retained={r["url"] for r in margin["retention"] if r["result"]["status"]=="pass"}
    assert retained==set(legacy["verified_final_urls"]) and len(retained)==191
    assert len(margin["authored_controls"])==6
    assert all(r["current"]["status"]=="pass" for r in margin["authored_controls"])
    before=set(old["verified_urls"])
    extra=set()
    for r in (margin,transform):
        paired=set()
        for row in r["results"]:
            if row["paired"]=="both_match_upstream_relationship":
                assert row["chromium"]["status"]==row["zig"]["status"]=="pass"
                assert row["operator"] in {"==","!="}
                paired.add(row["url"])
        assert paired==set(r.get("verified_ids",r.get("new_ids")))
        extra.update(paired)
    new=extra-before
    verified=before|extra
    assert len(new)>0 and len(verified)==old["verified"]+len(new)
    out=dict(revision=old["revision"],chromium_sha256=old["chromium_sha256"],native_sha256=margin["native_sha256"],
        denominator=40514,previous=len(before),verified=len(verified),pct=100*len(verified)/40514,target=4052,
        remaining=4052-len(verified),added=len(new),new_render_ids=sorted(new),verified_urls=sorted(verified),
        authored_controls=len(margin["authored_controls"]),render_regression_replayed=len(retained),
        report_sha256={"margins":hash_of(a.margins),"translations":hash_of(a.translations)})
    a.output.write_text(json.dumps(out,indent=2)+"\n")
    print({k:v for k,v in out.items() if k!="verified_urls"})
if __name__=="__main__":main()
