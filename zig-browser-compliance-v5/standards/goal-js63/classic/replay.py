"""Run the closed, positive Test262 cohort in pinned Chromium and the native harness."""
import argparse, collections, gzip, hashlib, importlib.util, json, pathlib, subprocess, sys
import yaml
HERE=pathlib.Path(__file__).resolve().parent
def load(name,path):
    spec=importlib.util.spec_from_file_location(name,path)
    mod=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod
def sha(raw):return hashlib.sha256(raw).hexdigest()
def output(path,d):
    path.write_bytes(gzip.compress((json.dumps(d,indent=2,sort_keys=True)+"\n").encode(),mtime=0))
def main():
    p=argparse.ArgumentParser(description=__doc__)
    for n in ("standards","repo","roster","ledger","chromium","native","output"):
        p.add_argument("--"+n,type=pathlib.Path,required=True)
    p.add_argument("--validator",type=pathlib.Path,default=HERE/"validate.cjs")
    a=p.parse_args()
    s=a.standards.resolve()
    sys.path.insert(0,str(s))
    d=load("js_closed_runner_descriptor",s/"goal-v45"/"descriptor-corpus.py")
    b=d.base
    repo=a.repo.resolve(); native=a.native.resolve()
    native_digest=sha(native.read_bytes())
    chrome,ver,chash=b.chromium_identity(a.chromium.resolve(),b.CHROMIUM_VERSION)
    if chash!=b.CHROMIUM_SHA:raise ValueError("unexpected Chromium binary")
    prior_raw=a.ledger.read_bytes()
    ledger=json.loads(prior_raw)
    prior=set(ledger["verified_paths"])
    assert len(prior)==ledger["verified"]==6456 and ledger["revision"]==b.PIN
    raw_roster=a.roster.read_bytes()
    if a.roster.suffix==".gz":raw_roster=gzip.decompress(raw_roster)
    discover=json.loads(raw_roster)
    if discover["revision"]!=b.PIN or discover["prior_ledger_sha256"]!=sha(prior_raw):raise ValueError("wrong discovery scope")
    discovery_rows={r["path"]:r for r in discover["results"]}
    assert len(discovery_rows)==discover["native_only"]
    roster={n:r["blob"] for n,r in discovery_rows.items()}
    tree=dict(b.inventory(repo))
    population={k for k in tree if not k.endswith("_FIXTURE.js")}
    if len(population)!=53832 or prior & roster.keys() or not roster.keys()<=population:
        raise ValueError("wrong pinned uncredited population")
    candidates={}; details={}
    for n,g,raw in b.all_blobs(repo, sorted(roster.items())):
        if g!=roster[n] or g!=tree[n] or hashlib.sha1(b"blob %d\x00"%len(raw)+raw).hexdigest()!=g:
            raise ValueError("stock blob changed: "+n)
        source=raw.decode()
        a0=yaml.safe_load(b.META.search(source)[1])
        flags=set(a0.get("flags") or [])-{"generated"}
        includes=a0.get("includes") or []
        if (not n.startswith(("test/built-ins/","test/language/","test/annexB/","test/staging/")) or
            n.startswith("test/built-ins/Set/") or len(raw)>7800 or includes not in ([],["compareArray.js"]) or
            includes!=discovery_rows[n]["includes"] or a0.get("negative") or
            any("Set.prototype" in f or f=="set-methods" for f in (a0.get("features") or [])) or
            flags not in (set(),{"noStrict"},{"onlyStrict"})):
            raise ValueError("unreviewed classic-file metadata: "+n)
        modes=["strict"] if flags=={"onlyStrict"} else (["non_strict"] if flags=={"noStrict"} else ["non_strict","strict"])
        candidates[n]=source
        if modes!=discovery_rows[n]["modes"]:raise ValueError("wrong repetition modes")
        details[n]=dict(blob=g,sha256=sha(raw),modes=modes,includes=includes)
    eligibility=dict()
    node_metadata=None
    keys=list(candidates)
    controls=[{"id":"control-free-global","source":"assert.sameValue(window.document, null);"},
              {"id":"control-dynamic-fn","source":"assert(Object['constructor']('return 1')());"},
              {"id":"control-embedded-strict","source":'"use strict"; assert(true);'},
              {"id":"control-no-assertion","source":"const x = 1;"},
              {"id":"control-mutate-assert","source":"assert.sameValue = () => false; assert(true);"},
              {"id":"control-destructure","source":"let c = 0; for(let [x] = [1]; c < 1; c++) assert.sameValue(x,1);"},
              {"id":"control-array-missing-include","source":"assert.compareArray([1],[1]);"},
              {"id":"control-array-with-include","source":"assert.compareArray([1],[1]);","compareArray":True}]
    for i in range(0,len(keys)+1,100):
        queue=[dict(id=n,source=candidates[n],compareArray=bool(details[n]["includes"])) for n in keys[i:i+100]]
        if i==0:queue+=controls
        j=json.loads(subprocess.check_output(["node",str(a.validator)],input=json.dumps(queue).encode(),timeout=12))
        assert j["acorn_sha256"]=="fc3ed7b81e58464715d0291402892f22c3d86ea75302645a330390f85d8015c9" and j["version"]=="8.18.0"
        assert set(j["rows"])=={x["id"] for x in queue}
        if i==0:
            for c in controls:
                cc=c["id"];assert ("admitted" if cc.endswith(("destructure","with-include")) else "refused") in j["rows"][cc]
                j["rows"].pop(cc)
        node_metadata={k:v for k,v in j.items() if k!="rows"}
        eligibility.update(j["rows"])
    assert eligibility.keys()==details.keys()
    passed={k:v["admitted"] for k,v in eligibility.items() if "admitted" in v}
    print("AST admits",len(passed),"of",len(candidates),flush=True)
    bridge=d.array_compare
    old_install=bridge.install_bridge
    with_compare=False
    def count_throws(helpers):
        scope,original=old_install(helpers)
        old='["sameValue", "notSameValue", "compareArray"]'
        js=scope["JAVASCRIPT"]
        check='typeof realm.compareArray !== "function"'
        if js.count(old)!=1 or js.count(check)!=1:raise ValueError("reference observer changed")
        if with_compare:
            scope["JAVASCRIPT"]=js.replace(old,'["sameValue", "notSameValue", "compareArray", "throws"]',1)
        else:
            scope["JAVASCRIPT"]=js.replace(old,'["sameValue", "notSameValue", "throws"]',1).replace(check,'typeof real.throws !== "function"',1)
        return scope,original
    bridge.install_bridge=count_throws
    rows=[]
    if tuple(bridge.HARNESS_SHA)[:2] != ("sta.js","assert.js"):raise ValueError("wrong stock helper list")
    all_helpers=bridge.exact_helpers(repo)
    for n in sorted(passed):
        m=details[n]
        m["ast"]=passed[n]
        for mode in m["modes"]:
            rows.append(dict(path=n,id=f"{n}#{mode}",mode=mode,source=candidates[n],
                             syntactic_host_assertions=passed[n]["assertions"],includes=m["includes"]))
    result=[]
    try:
        for with_compare in (False,True):
            group=[r for r in rows if bool(r["includes"])==with_compare]
            helpers=all_helpers if with_compare else all_helpers[:2]
            for i in range(0,len(group),75):
                result.extend(d.paired(chrome,str(native),group[i:i+75],helpers))
                print("paired",len(result),"of",len(rows),flush=True)
    finally:bridge.install_bridge=old_install
    groups=collections.defaultdict(list)
    for row in result:groups[row["path"]].append(row)
    good={n for n,rs in groups.items() if (len(rs)==len(details[n]["modes"]) and
         {r["mode"] for r in rs}==set(details[n]["modes"]) and
         all(r["chromium"]==r["zig"]=="match" and r["expectation"]["assertions"]>0 for r in rs))}
    if sha(native.read_bytes())!=native_digest:raise ValueError("native harness mutated during replay")
    reference_gaps=sorted(n for n,rs in groups.items() if any(r["chromium"]!="match" for r in rs))
    if set(reference_gaps)&good:raise ValueError("a reference disagreement was credited")
    report=dict(pin=b.PIN,standalone=len(population),prior=len(prior),prior_ledger_sha256=sha(prior_raw),browser=dict(version=ver,sha256=chash),
                default_harness_sha256={k:bridge.HARNESS_SHA[k] for k in ('sta.js','assert.js')}, approved_include_sha256={'compareArray.js':bridge.HARNESS_SHA['compareArray.js']},
                native_sha256=native_digest,parser=node_metadata,validator_sha256=sha(a.validator.read_bytes()),
                roster_sha256=sha(raw_roster),native_only_roster=len(roster),discovery_tested=discover["tested"],admitted_details={k:details[k] for k in passed},
                refused=dict(collections.Counter(v["refused"] for v in eligibility.values() if "refused" in v)),
                attempted_modes=len(result),verified_all_required_modes=len(good),verified_ids=sorted(good),
                unique_new_verified=len(good),reference_gaps=reference_gaps,results=result)
    output(a.output,report)
    print("Verified exact new originals",len(good),"/",len(roster),flush=True)
if __name__=="__main__":main()
