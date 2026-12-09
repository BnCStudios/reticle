"""Pair exact unchanged static calculated inset WPT files in both native CLI and sandboxed Chromium."""
import argparse, concurrent.futures, hashlib, importlib.util,json,re
from collections import Counter
from pathlib import Path
from tempfile import TemporaryDirectory
D=Path(__file__).resolve().parent
ROOT=D.parents[2]; std=ROOT/"zig-browser-compliance-v5/standards"
spec=importlib.util.spec_from_file_location("reference",std/"goal-css45/values-reftests.py")
v=importlib.util.module_from_spec(spec); spec.loader.exec_module(v)
wpt=v.wpt
s=ROOT/"wpt-css-corpus-v12"/("wpt-"+wpt.REVISION)
g=ROOT/"chromium-reference-local/wpt-official-v7/source"
chrome=next((ROOT/"chromium-reference-local/browsers").rglob("chrome-headless-shell-linux64/chrome-headless-shell"))
raster=Path("/usr/bin/inkscape")
archive=ROOT/"wide-conformance-v16/css-inventory-v15.json"
a=argparse.ArgumentParser();a.add_argument("--baseline",type=Path,required=True);a.add_argument("--candidate",type=Path,required=True);a.add_argument("--output",type=Path,required=True)
a.add_argument("--native-default",action="store_true")
p=a.parse_args();baseline=p.baseline.resolve(strict=True);candidate=p.candidate.resolve(strict=True)
def pin(f):return hashlib.sha256(f.read_bytes()).hexdigest()
hashes={str(baseline):pin(baseline),str(candidate):pin(candidate),str(chrome):pin(chrome)}
blobs=wpt.git_blobs(g)
roster=v.pin(archive,blobs);assert hashes[str(chrome)]==v.CHROME_SHA
wpt.css_references_network=v.safe_css_comments
profile=[] if p.native_default else ["--certify-static","--standards-body-flow"]
promoted=[]
for row in roster["eligible"]:
    test=row["test"]
    if not test.startswith("css/css-values/") or not re.search(r"calc-offsets-(?:absolute|relative)-(?:top|right|bottom|left)-\d+\.html$",test):continue
    r={k:row[k] for k in ("url","test","reference","operator","test_blob","reference_blob")}
    for side in ("test","reference"):
        body=wpt.verified_bytes(s/r[side],blobs[r[side]])
        assert blobs[r[side]][1]==r[side+"_blob"] and not wpt.safety(body)
    promoted.append(r)
print(f"Sealed families: {len(promoted)} exact original WPT pairs",flush=True)
def render(zig,row,tmp,label):
    pictures=[]
    for side in ("test","reference"):
        raw=wpt.verified_bytes(s/row[side],blobs[row[side]])
        pictures.append(wpt.zig_pixels(zig,raster,raw,tmp,label+side,native_args=profile))
    rejected={side:x for side,x in zip(("test","reference"),pictures) if isinstance(x,dict)}
    if rejected:return {"status":"error" if any(t["status"]=="error" for t in rejected.values()) else "unsupported","details":rejected}
    return wpt.pair_status(*pictures,row["operator"])
def native(r):
    with TemporaryDirectory(prefix="inset-native-") as p:
        tmp=Path(p)
        return {**r,"baseline":render(baseline,r,tmp,"before"),"zig":render(candidate,r,tmp,"after"),
                    "chromium":{"status":"pending_persistent_capture"}}
with concurrent.futures.ThreadPoolExecutor(3) as pool:rows=list(pool.map(native,promoted))
server,worker,pages=wpt.serve()
try:v.persistent_reference(rows,s,blobs,chrome,server,pages)
finally:server.shutdown();server.server_close();worker.join()
for r in rows:
    ref=r["chromium"]["status"]
    for native_key,paired_key in (("baseline","baseline_paired"),("zig","paired")):
        native_s=r[native_key]["status"]
        r[paired_key]="both_match_upstream_relationship" if native_s==ref=="pass" else "native_mismatch" if native_s=="mismatch" and ref=="pass" else "unscored"
win="both_match_upstream_relationship"
gain=[r["url"] for r in rows if r["paired"]==win and r["baseline_paired"]!=win]
loss=[r["url"] for r in rows if r["paired"]!=win and r["baseline_paired"]==win]
for f,h in hashes.items():assert pin(Path(f))==h
report={"revision":wpt.REVISION,"denominator":40514,"chromium_sha256":hashes[str(chrome)],"candidate_sha256":hashes[str(candidate)],
        "baseline_sha256":hashes[str(baseline)],"original_roster_sha256":pin(archive),"profile":profile,"gained":gain,"lost":loss,
        "verified_ids":[r["url"] for r in rows if r["paired"]==win],"results":rows}
wpt.write_json(p.output,report)
print("baseline",Counter(r["baseline"]["status"] for r in rows),"candidate",Counter(r["zig"]["status"] for r in rows),
      "chromium",Counter(r["chromium"]["status"] for r in rows),"gain",gain,"loss",loss,flush=True)
