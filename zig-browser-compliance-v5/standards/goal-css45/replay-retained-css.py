"""Re-run previously verified CSS exact pairs on a chosen browser snapshot."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import argparse,json
from pathlib import Path
import subprocess,sys
from tempfile import TemporaryDirectory

ROOT=Path(__file__).resolve().parent.parent
sys.path.insert(0,str(ROOT))
from wide_css import git_blobs,verified_bytes,zig_pixels,pair_status

PIN="87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
PASS="both_match_upstream_relationship"
EDGE=("--certify-static","--standards-body-flow")
def main():
 p=argparse.ArgumentParser(description=__doc__)
 for n in ("source","git-tree","zig","default","flex","output","svg-rasterizer"):
  p.add_argument("--"+n,type=Path,required=True)
 p.add_argument("--jobs",type=int,default=2)
 a=p.parse_args()
 selected={}
 for report,profile in ((a.default,()),(a.flex,EDGE)):
  d=json.loads(report.read_bytes())
  if d["wpt_revision"]!=PIN:raise ValueError("CSS input pin mismatch")
  for r in d["results"]:
   if (r["standards_body"]["status"]==r["chromium"]["status"]=="pass" if profile else r["paired"]==PASS):
    if r["url"] in selected:raise ValueError("expected disjoint proven profiles")
    if r["chromium"]["status"]!="pass":raise ValueError("invalid frozen comparison")
    selected[r["url"]]=(r,profile)
 if len(selected)!=138:raise ValueError("Unexpected retained CSS cohort")
 blobs=git_blobs(a.git_tree)
 def one(task):
  prior,args=task
  out={x:prior[x] for x in ("url","reference","test","reference_blob","test_blob","operator","chromium")}
  body=[]
  for key in ("test","reference"):
   pin=blobs[prior[key]]
   if pin[1]!=prior[key+"_blob"]:raise ValueError("Pair bytes changed")
   body.append(verified_bytes(a.source/prior[key],pin))
  with TemporaryDirectory(prefix="css-retained-") as tmp:
   try:
    z=[zig_pixels(a.zig.resolve(),a.svg_rasterizer,b,Path(tmp),name,native_args=args) 
       for b,name in zip(body,("test","reference"),strict=True)]
    side={key:item for key,item in zip(("test","reference"),z,strict=True) if isinstance(item,dict)}
    out["zig"]=dict(status="not_retained",sides=side) if side else pair_status(*z,prior["operator"])
   except (OSError, ValueError, subprocess.TimeoutExpired) as e:
    out["zig"]={"status":"error","error":str(e)}
  out["paired"]=PASS if out["zig"]["status"]=="pass" else "unscored"
  out["profile"]=list(args)
  return out
 with ThreadPoolExecutor(max_workers=a.jobs) as t:
  out=list(t.map(one,selected.values()))
 ids=sorted(r["url"] for r in out if r["paired"]==PASS)
 d=dict(wpt_revision=PIN,chromium_sha256=CHROME,zig_sha256=sha256(a.zig.read_bytes()).hexdigest(),
        verified_urls=ids,retained=len(ids),lost=sorted(set(selected)-set(ids)),
        reference_scope="archived exact pinned Chromium renders and fresh native run",results=out)
 a.output.write_text(json.dumps(d,indent=2)+"\n")
 print(f"{len(ids)}/138 earlier exact CSS relations retained")
 return int(bool(d["lost"]))
if __name__=="__main__":raise SystemExit(main())
