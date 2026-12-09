"""Broaden admission via existing closed grammar without feature-witness routing."""
import argparse, collections, hashlib, importlib.util, json, os, pathlib, subprocess, sys
import yaml
here=pathlib.Path(__file__).resolve().parent
def load(name,path):
    spec=importlib.util.spec_from_file_location(name,path)
    mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod);return mod
f=load("extra_formals",here.parent/"goal-v47"/"iterations-formals.py")
c=load("extra_class",here.parent/"goal-v47"/"iterations-classes.py")
d=load("extra_descriptors",here.parent/"goal-v45"/"descriptor-corpus.py")
arr=load("extra_arrays",here.parent/"goal-v45"/"array-v45.py")
legacy=load("extra_legacy",here.parent/"goal-v43"/"primitive-legacy.py")
expanded="--expanded" in sys.argv
repo=pathlib.Path("wide-test262-source")
base=c.base
Refusal=base.Refusal
CLOSED_ERRORS=tuple({base.Refusal,f.base.Refusal,d.base.Refusal,arr.base.Refusal,legacy.base.Refusal})
pin=base.PIN
sha=lambda raw: hashlib.sha256(raw).hexdigest()
def classify(raw):
    if len(raw)>8150:raise Refusal("source_limit")
    source=raw.decode()
    m=base.META.search(source)
    if m is None:raise Refusal("metadata_missing")
    info=yaml.safe_load(m[1])
    if not isinstance(info,dict) or info.get("negative"):raise Refusal("positive_classic_only")
    if "__zig_test262_phase_start_v16" in source:raise Refusal("private_marker")
    flags=info.get("flags") or []
    if not isinstance(flags,list) or len(set(flags))!=len(flags):raise Refusal("metadata_invalid")
    flags=[flag for flag in flags if flag!="generated"]
    if flags not in ([],["onlyStrict"],["noStrict"]):raise Refusal("unsupported_flags")
    modes=["strict"] if flags==["onlyStrict"] else (["non_strict"] if flags==["noStrict"] else ["non_strict","strict"])
    includes=info.get("includes") or []
    if not isinstance(includes,list) or len(set(includes))!=len(includes) or set(includes)-d.ALLOWED_INCLUDE:raise Refusal("unsupported_helpers")
    reasons=[]
    if expanded:
        if includes in ([],["compareArray.js"]):
            try:
                src,expected,arr_modes,tags=arr.classify(raw)
                n=expected.get("assertions",expected.get("assertions_min",0))
                if arr_modes!=modes or n<=0:raise Refusal("array_modes_or_assertions")
                return src,n,modes,tags,includes,"array"
            except CLOSED_ERRORS as e:reasons.append(str(e))
        if not includes:
            try:
                src,expected,legacy_modes,tags=legacy.classify(raw,True,True)
                n=expected.get("assertions",0)
                if legacy_modes!=modes or n<=0:raise Refusal("legacy_modes_or_assertions")
                return src,n,modes,tags,includes,"legacy"
            except CLOSED_ERRORS as e:reasons.append(str(e))
        raise Refusal(reasons[0] if reasons else "expanded_helpers")
    if includes in ([],["compareArray.js"]):
        try:
            n,tags=f.it.IterableIterations.program(f.WiderFormal(source,includes))
            if n==0:raise Refusal("no_assertion")
            return source,n,modes,tags,includes,"formal"
        except CLOSED_ERRORS as e:reasons.append(str(e))
    if '"use strict"' not in source and "'use strict'" not in source:
        try:
            n,tags=d.DescriptorEnumerate(source,set(includes)).program()
            if n==0:raise Refusal("no_assertion")
            return source,n,modes,tags,includes,"descriptor"
        except CLOSED_ERRORS as e:reasons.append(str(e))
    raise Refusal(reasons[0] if reasons else "unsupported_helpers")

def prior():
    cw=here.parent/"goal-v47"
    ids=set(json.loads((cw/"classes-prior-ids.json").read_bytes()))
    for path in (cw/"classes-ordinary-stage.json",here/"object-exact-normalized.json",here/"json-exact-normalized.json"):
        ids.update(json.loads(path.read_bytes())["verified_ids"])
    assert len(ids)==5115,len(ids)
    return ids

def main():
    cli=argparse.ArgumentParser(__doc__)
    cli.add_argument("--expanded",action="store_true")
    cli.add_argument("--sealed-replay",type=pathlib.Path,
                     help="Reprove every accepted path from this exact-ID report on --native")
    cli.add_argument("--native",type=pathlib.Path,default=pathlib.Path("wide-conformance-v48/object-ops-stage/out-json/bin/zig-test262-subset"))
    cli.add_argument("--output",type=pathlib.Path)
    a=cli.parse_args()
    native=a.native.resolve()
    if not a.sealed_replay and sha(native.read_bytes())!="9fd0c1512322153c97ee093afb8e91b5a5b4ff9835a26bb23b35805260d59e94":raise ValueError("baseline binary SHA")
    if a.sealed_replay and not a.output:cli.error("--sealed-replay requires --output")
    sealed=json.loads(a.sealed_replay.read_bytes()) if a.sealed_replay else None
    if sealed and (sealed["pin"]!=pin or sealed["unique_new_verified"]!=len(set(sealed["verified_ids"]))):raise ValueError("invalid evidence")
    targets=set(sealed["verified_ids"]) if sealed else set()
    chrome,version,chash=base.chromium_identity(next(p for p in pathlib.Path("chromium-reference-local/browsers").rglob("chrome-headless-shell") if p.is_file()),base.CHROMIUM_VERSION)
    assert chash==f.it.CHROME_SHA
    excludes=prior()
    if expanded:excludes.update(json.loads((here/"extra-closed.json").read_bytes())["verified_ids"])
    entries=[(p,b) for p,b in base.inventory(repo) if "_FIXTURE" not in p.rsplit("/",1)[1] and p not in excludes and (not sealed or p in targets)]
    if sealed and len(entries)!=len(targets):raise ValueError("missing pinned targets")
    records={}; passes={}; refusals=collections.Counter(); native_passes=[]; failures=collections.Counter()
    for path,blob,raw in base.all_blobs(repo,entries):
        try: src,n,modes,tags,includes,kind=classify(raw)
        except (UnicodeError,yaml.YAMLError,*CLOSED_ERRORS) as e:refusals[(str(e) if isinstance(e,CLOSED_ERRORS) else type(e).__name__)]+=1;continue
        records[path]=dict(blob=blob,sha256=sha(raw),modes=modes,tags=tags,includes=includes,classifier=kind)
        if sealed and records[path]!=sealed["admitted_details"][path]:raise ValueError("changed proof admission")
        group=[]
        for mode in modes:
            row=dict(path=path,id=f"{path}#{mode}",mode=mode,source=src,syntactic_host_assertions=n,syntactic_assertions=n,includes=includes)
            group.append(row)
            if sealed:continue
            outcome=d.native_case(str(native),row)
            if outcome["error_name"] is not None or outcome["assertion_failed"] or outcome["assertions"]<=0:
                failures[outcome["error_name"] or ("assertion_failure" if outcome["assertion_failed"] else "unobserved_assertions")]+=1
                break
        else:native_passes+=group
    print("admitted",len(records),"native provisional",len({r["path"] for r in native_passes}),"refusals",refusals.most_common(20),"native gaps",failures.most_common(20),flush=True)
    groups=collections.defaultdict(list)
    for row in d.paired(chrome,str(native),native_passes,d.helper_sources(repo)):
        groups[row["path"]].append(row)
    good={p for p,recs in groups.items() if len(recs)==len(records[p]["modes"]) and all(r["zig"]==r["chromium"]=="match" and r["expectation"]["assertions"]>0 for r in recs)}
    result=dict(pin=pin,standalone=53832,prior=len(excludes),native_sha256=sha(native.read_bytes()),browser=dict(sha256=chash,version=version),admitted_details=records,verified_ids=sorted(good),unique_new_verified=len(good),results=[r for vs in groups.values() for r in vs],refused=dict(refusals),native_gaps=dict(failures))
    result["attempted_modes"]=len(result["results"])
    result["verified_all_required_modes"]=len(good)
    if sealed:result["lost_verified_ids"]=sorted(targets-good)
    (a.output or (here/("extra-closed-expanded.json" if expanded else "extra-closed.json"))).write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")
    print("new",len(good),flush=True)
if __name__=="__main__":main()
