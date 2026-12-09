"""Compare native diagnostics for the exact v44 paired pass roster to the frozen v43/v44 reference."""
import argparse
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import subprocess
import sys

BASE=Path(__file__).resolve().parent.parent
sys.path.insert(0,str(BASE))
from wide_js import all_blobs, inventory, PIN
from test262_modes_v16 import run_native
from verify_progress import v43

ORDINARY=("frozen-modes-final","closed-regression","function-modes-final","aggregates-regression",
          "deletes-regression","array-results-v43","primitive-legacy-definitive","string-combined","bigint-final")
V45=("descriptor-enumerate-final","array-final-v45","string-final","number-decimal-lane")
SPECIAL=("exceptions-regression","strings-regression","pin-migration-regression")
V44=("legacy-boxed-final","legacy-flow-expanded-final","legacy-flow-modern-final",
     "string-lossless-final","array-callback-results-v44","array-compare-results-v44")

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("repo","harness","output"):
        p.add_argument("--"+key,type=Path,required=True)
    a=p.parse_args()
    root=BASE/"goal-v43"
    base=v43.load(BASE/"goal-v41/test262-union.json")
    d=v43.load(BASE/"goal-v42/test262-progress.json")
    q=v43.load(root/"test262-progress.json")
    z=v43.load(BASE/"goal-v44/test262-progress.json")
    y=v43.load(BASE/"goal-v45/test262-progress.json")
    prior={i for s in base["segments"].values() for i in s}
    for r in d,q,z,y:
        prior.update(i for lane in r["lanes"] for i in lane["files"])
    assert len(prior)==y["verified"]==3621
    lock=v43.load(Path(__file__).with_name("prior-replay-lock.json"))
    paths={}
    modes=defaultdict(dict)
    refs=defaultdict(list)
    helper_modes={}

    def add(path, meta, mode, expected, source):
        if path not in prior:
            return
        if mode=="sloppy": mode="non_strict"
        m=(meta.get("blob",meta.get("git_blob")),meta.get("sha256",meta.get("source_sha256")))
        assert all(m)
        assert paths.setdefault(path,m)==m,path
        expected=dict(expected)
        expected.setdefault("phase",None)
        assert modes[path].setdefault(mode,expected)==expected,(path,mode)
        refs[path].append(source)
        if "propertyHelper.js" in meta.get("includes", ()): helper_modes[path]=True

    for name in ORDINARY+SPECIAL+V44+V45:
        f=(BASE/"goal-v45" if name in V45 else BASE/"goal-v44" if name in V44 else root)/(name+".json")
        assert v43.digest(f)==lock[name]
        r=v43.load(f)
        assert (r.get("pin") or r.get("revision") or r.get("test262_revision"))==PIN
        if name in ORDINARY or name in V44 or name in V45:
            assert r["browser"]["sha256"]==v43.CHROMIUM and r["native_sha256"]==(y if name in V45 else z if name in V44 else q)["native_sha256"]
            eligible=set(v43.collect(r))
            for row in r["results"]:
                k=row["path"]
                if k in eligible:
                    add(k,r["admitted_details"][k],row["mode"],row["zig_observed"],name)
        elif name=="exceptions-regression":
            assert r["chromium_sha256"]==v43.CHROMIUM
            for item in r["cases"]:
                if item["status"]=="pass":
                    for mode in item["modes"]:
                        assert mode["status"]=="pass"
                        add(item["case"],item,mode["mode"],mode["zig"],name)
        elif name=="strings-regression":
            assert r["chromium_sha256"]==v43.CHROMIUM and r["native_harness_sha256"]==q["native_sha256"]
            for item in r["files"]:
                if item["pass"]:
                    for key, mode in item["modes"].items():
                        assert mode["pass"]
                        add(item["path"],item,key,mode["native"],name)
        else:
            assert r["chromium"]["sha256"]==v43.CHROMIUM and r["native_sha256"]==q["native_sha256"]
            for item in r["files"]:
                if item["verified"]:
                    for mode in item["modes"]:
                        assert mode["zig"]==mode["chromium"]=="match"
                        add(item["path"],mode,mode["mode"],mode["zig_observed"],name)

    tree=dict(inventory(a.repo))
    assert set(paths)==prior and len(tree)==54126
    queue=[]
    for path,oid,raw in all_blobs(a.repo,[(p,tree[p]) for p in sorted(prior)]):
        assert paths[path]==(oid,hashlib.sha256(raw).hexdigest())
        assert sorted(modes[path])==sorted(v43.expected_modes(raw)),path
        src=raw.decode("utf-8")
        queue.extend((path,mode,src,expected) for mode,expected in sorted(modes[path].items()))
    exe=a.harness.resolve(strict=True)
    def replay(item):
        path,mode,src,expected=item
        try:
            if helper_modes.get(path):
                payload=(('"use strict";\n' if mode=="strict" else "")+src).encode()
                cp=subprocess.run([exe,"--phase-json","--property-helper"],input=payload,capture_output=True,timeout=6)
                if cp.returncode or cp.stderr: raise ValueError("bad native helper response")
                observed=json.loads(cp.stdout)
            else:
                observed=run_native(exe,dict(source=src,mode=mode))
        except (ValueError,OSError,subprocess.SubprocessError) as e:
            observed={"runner_error":str(e)}
        return dict(path=path,mode=mode,expected=expected,observed=observed,ok=observed==expected)
    with ThreadPoolExecutor(max_workers=5) as pool:
        rows=list(pool.map(replay,queue))
    gaps=[r for r in rows if not r["ok"]]
    lost=sorted({r["path"] for r in gaps})
    data=dict(pin=PIN,native_sha256=v43.digest(exe),reference_source="unchanged paired v43–v45 observations from audited closed roster",
              chromium_sha256=v43.CHROMIUM,prior_files=len(prior),verified=len(prior)-len(lost),
              strict_sloppy_mode_reruns=len(rows),lost=lost,gaps=gaps,prior_report_sha256=lock)
    a.output.write_text(json.dumps(data,indent=2)+"\n")
    print(f"{data['verified']}/{len(prior)} prior verified files retained ({len(rows)} modes); {len(lost)} regressions.")
    return int(bool(lost))

if __name__=="__main__":
    raise SystemExit(main())
