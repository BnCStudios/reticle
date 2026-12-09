#!/usr/bin/env python3
"""Validate the eight rectangle-only original pairs on an immutable renderer."""
import argparse,gzip,importlib.util,json,re,subprocess
from pathlib import Path
from hashlib import sha256
import rect_only as g

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("workspace","release","native","report","output"):
        p.add_argument("--"+k,type=Path,required=True)
    a=p.parse_args()
    root=Path(__file__).resolve().parent
    spec=importlib.util.spec_from_file_location("static_census", root/"static-census.py")
    m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
    x=m.load_helpers(a.workspace,a.release)
    w,b=x.wpt,x.m
    raw=a.report.read_bytes();old=json.loads(gzip.decompress(raw))
    assert old["revision"]==w.REVISION and old["denominator"]==40514 and old["chromium_sha256"]==b.helper.CHROME_SHA
    assert b.digest(a.native)==old["native_sha256"] and b.digest(b.CHROME)==b.helper.CHROME_SHA
    assert old["profile_plain_noto"] and not old.get("profile_ahem_bold") and not old.get("strict_ahem_role")
    assert not old["new_verified_ids"] and old["dispositions"]=={"native_pass:chromium_pass":8}
    rows=old["results"]
    assert len(rows)==8 and {r["url"] for r in rows}==g.URLS
    blobs=w.git_blobs(b.GIT)
    for route,(git,pin,mime) in x.AHEM_PINS.items():
        assert b.digest(b.SOURCE/route[1:])==pin
    for row in rows:
        rgb=g.common_row(row)
        evidence={}
        for side in ("test","reference"):
            path=row[side]
            gi=blobs[path]
            raw=w.verified_bytes(b.SOURCE/path,gi)
            assert b.sha(raw)==row[side+"_sha256"] and gi[1]==row[side+"_blob"]
            data=g.source_check(raw)
            cmd=[str(a.native),"snapshot","--viewport","800","600","--certify-static","--standards-body-flow",
                 "--recover-static-html",*x.AHEM_FLAGS]
            p=subprocess.run(cmd,input=raw,capture_output=True,timeout=12,check=True)
            snap=json.loads(p.stdout)
            assert not re.search(r"<(?:text|use)\b",snap["svg"]) and snap["actions"]==[]
            evidence[side]={**data,"git_blob":gi[1],"native_no_ink":True,"native_no_actions":True}
        row["rect_only_role"]={"method":g.METHOD,"equal_rgb_sha256":rgb,"sources":evidence}
        row["disposition"]="both_match_upstream_relationship"
    assert b.digest(a.native)==old["native_sha256"]
    old.update(new_verified_ids=sorted(g.URLS),dispositions={"both_match_upstream_relationship":8},
               rect_only_method=g.METHOD,proof_source_sha256=b.digest(a.report),total_cases=8,
               actual_two_engine_comparisons=8)
    a.output.write_bytes(gzip.compress((json.dumps(old,sort_keys=True,separators=(",",":"))+"\n").encode(),mtime=0))
    print("Verified eight current original two-engine rectangle pairs with no font demand")
if __name__=="__main__":main()
