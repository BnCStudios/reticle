"""Combine frozen v48 CSS lanes with fresh verified v49 computed witnesses."""
import argparse, hashlib, importlib.util, json
from pathlib import Path
D=Path(__file__).resolve().parent; ST=D.parent
def module(name,p):
    spec=importlib.util.spec_from_file_location(name,p);mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod);return mod
def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def read(p):return json.loads(p.read_bytes())
a=argparse.ArgumentParser()
a.add_argument("--isolated",type=Path,required=True);a.add_argument("--stateful",type=Path,required=True);a.add_argument("--native",type=Path,required=True);a.add_argument("--output",type=Path,required=True)
opts=a.parse_args()
old_path=ST/"goal-css48/release-css-progress.json"
old_isolated_path=ST/"goal-css48/release-computed.json"
old=read(old_path);old_ids=set(old["verified_urls"]);old_isolated=set(read(old_isolated_path)["verified_ids"])
if old["verified"]!=569 or len(old_ids)!=569 or not old_isolated <= old_ids: raise ValueError("frozen release mismatched")
w=module("computed_state",D/"exact-extra.py")
seal=module("previous_union",ST/"goal-css48/seal-progress.py")
isolated=read(opts.isolated);state=read(opts.stateful)
for lane,key in ((isolated,"global_css_variants"),(state,"population")):
    if lane["revision"]!=old["revision"] or lane[key]!=old["denominator"] or lane["chromium_sha256"]!=old["chromium_sha256"] or lane["native_sha256"]!=digest(opts.native):
        raise ValueError("release pin mismatch")
if not isolated["native_control_guard"] or not isolated["chromium_control_guard"]: raise ValueError("probe controls failed")
orig={r["id"]:r for r in w.base.prepare(True,True)[0]}
state_orig={r["id"]:r for r in w.exact_extra()[0]}
verified=seal.validated_lane(isolated,orig,isolated["verified_ids"],"fresh_chromium","native",w.base.assess,w.base.name)
extra=seal.validated_lane(state,state_orig,state["verified_ids"],"chromium","native",w.base.assess,w.base.name)
for r in state["results"]:
    if r["id"] in extra:
        assert r["specified_history_complete"]
        assert len(r["calls"]) == len(r["specified_history_native"])
        assert all(w.base.assess(c,o)=="pass" for c,o in zip(r["calls"],r["specified_history_native"],strict=True))
if not old_isolated<=verified or extra & verified:raise ValueError("loss or double count")
all_verified=old_ids|verified|extra
new=all_verified-old_ids
report={"revision":old["revision"],"denominator":old["denominator"],"chromium_sha256":old["chromium_sha256"],
        "verified":len(all_verified),"previous":len(old_ids),"added":len(new),"pct":100*len(all_verified)/old["denominator"],
        "target":4052,"remaining":4052-len(all_verified),"computed_isolated_total":len(verified),"computed_state_total":len(extra),
        "native_sha256":digest(opts.native),"verified_urls":sorted(all_verified),"added_ids":sorted(new),
        "reports":{"prior":digest(old_path),"isolated":digest(opts.isolated),"stateful":digest(opts.stateful)}}
opts.output.write_text(json.dumps(report,indent=2)+"\n")
print({k:v for k,v in report.items() if k not in {"verified_urls","added_ids"}})
