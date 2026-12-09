"""Closed original WPT replay for typed transforms, perspective and their WebKit aliases."""
import argparse, gzip, hashlib, importlib.util, json, re, sys
from pathlib import Path

def load(name, path):
    spec=importlib.util.spec_from_file_location(name,path)
    m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
    return m

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ("standards","corpus-root","ledger","specified","computed","chromium","output"):
        p.add_argument("--"+arg,type=Path,required=True)
    p.add_argument("--native-only",action="store_true")
    a=p.parse_args()
    exact=load("exact",a.standards/"goal-css47/cssom-exact.py")
    base=load("computed_exact",a.standards/"goal-css47/computed-exact.py")
    root=a.corpus_root.resolve(strict=True)
    source=root/"wpt-css-corpus-v12"/("wpt-"+exact.REVISION)
    for m in [exact,base.s]:
        m.SOURCE=source
        m.TREE=root/"chromium-reference-local/wpt-official-v7/source"
        m.INV=root/"wide-conformance-v16/css-inventory-v15.json"
    blobs=exact.git_blobs(exact.TREE)
    inv=json.loads(exact.INV.read_bytes())
    ledger=json.loads(a.ledger.read_bytes())
    previous=set(ledger["verified_urls"])
    assert len(previous)==ledger["verified"] and ledger["denominator"]==40514 and ledger["revision"]==exact.REVISION
    assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()==exact.CHROME
    sys.path.insert(0,str(source/"tools")); import localpaths
    from manifest.sourcefile import SourceFile
    # Guard prefixed aliases without widening the accepted JS grammar.
    exact.NAME = re.compile(r"(?:transform|perspective|transform-origin|perspective-origin|-webkit-transform|-webkit-perspective)\Z")
    base.m.PROP_RE = exact.NAME
    props={"transform","perspective","transform-origin","perspective-origin","-webkit-transform","-webkit-perspective"}
    names={"transform-valid.html","transform-invalid.html","transform-computed.html",
           "perspective-computed.html","transform-origin-computed.html","perspective-origin-computed.html","webkit-transform-valid.tentative.html",
           "webkit-perspective-valid.tentative.html","webkit-perspective-invalid.tentative.html"}
    def computed_calls(body):
        if not re.match(r"\s*let\b",body):
            return base.m.parse_script(body)
        # Closed grammar for a one-dimensional list of CSS.supports-guarded
        # aliases. Extract literal calls and expand only native-supported
        # branches. Browser replay uses the original source, then checks
        # identical test names and order, so supports disagreement fails.
        m=re.fullmatch(r'\s*let props = \["transform"\];(?P<branches>(?:\s*if \(CSS\.supports\("[-a-z]+", "none"\)\) \{\s*props\.push\("[-a-z]+"\);\s*\})+)\s*for \(let prop of props\) \{(?P<body>.*)\}\s*',body,re.S)
        if not m:raise ValueError("not a closed supported-alias loop")
        branches=re.findall(r'CSS\.supports\("([-a-z]+)", "none"\)\) \{\s*props\.push\("([-a-z]+)"\);',m['branches'])
        assert all(probe==append and probe in {"-webkit-transform","-moz-transform"} for probe,append in branches)
        resolved=["transform"]
        for alias,_ in branches:
            if exact.native_query(a.specified,(alias,"none"))["status"]=="valid":resolved.append(alias)
        body=m["body"]
        assert len(re.findall(r"\bprop\b",body))==len(re.findall(r"test_computed_value\(prop,",body))
        return [c for alias in resolved for c in base.m.parse_script(body.replace("test_computed_value(prop,",f'test_computed_value("{alias}",'))]
    reports={k:[] for k in ["specified","computed"]}
    for file in inv["files"]:
        path=file["path"]
        if file["type"]!="testharness" or not (path.startswith("css/css-transforms/parsing/") and Path(path).name in names): continue
        raw=exact.verified_bytes(source/path,blobs[path])
        manifest_type, variants=SourceFile(str(source),path,"/",hash=blobs[path][1],contents=raw).manifest_items()
        assert manifest_type=="testharness" and [v.url for v in variants]==["/"+path]
        ident={"id":"/"+path,"path":path,"blob":blobs[path][1],"sha256":hashlib.sha256(raw).hexdigest()}
        assert ident["id"] not in previous
        if b"test_valid_value" in raw or b"test_invalid_value" in raw:
            kind="specified"
            f=exact.Fixture(raw)
            calls=[c for body in f.scripts for c in exact.parse_calls(body)]
            helpers=f.helpers
            row={}
        else:
            kind="computed"
            f=base.m.Fixture(raw)
            calls=[c for body in f.inline for c in computed_calls(body)]
            # Project explicit author styles only. The native computation
            # recognizes definite px content widths, not imagined layout.
            admitted=base.m.SIMPLE_SETUP
            base.m.SIMPLE_SETUP={"font-size","container-type","width","height"}
            try: setup,_=base.m.static_context(f.setup)
            finally: base.m.SIMPLE_SETUP=admitted
            assert all((d["property"] not in {"container-type","width"} or
                       ((d["selector"][1:] in f.target_ancestry or (d["property"]=="width" and d["selector"]=="#target")) and
                        (d["value"] in {"size","inline-size","normal"} if d["property"]=="container-type"
                          else re.fullmatch(r"[0-9]+(?:\.[0-9]+)?px",d["value"])))) for d in setup)
            row={"target_tag":f.target_tag,"target_parent":f.target_parent,"target_ancestry":f.target_ancestry,"setup":setup}
            row["context"]=base.case_context(row)
            helpers=f.external
        assert calls and {c["property"] for c in calls} <= props
        row.update(ident,helpers=helpers,calls=calls,properties=sorted({c["property"] for c in calls}))
        reports[kind].append(row)
    for kind, rows in reports.items():
        native=getattr(a,kind).resolve(strict=True)
        for row in rows:
            if kind=="specified":
                got=[exact.native_query(native,(c["property"],c["value"])) for c in row["calls"]]
                status=[exact.assess(c,n) for c,n in zip(row["calls"],got,strict=True)]
                row.update(native_complete=all(s=="pass" for s in status),status=status,live=got)
            else:
                blob=json.dumps(row["context"],sort_keys=True,separators=(",",":")).encode()
                got=[base.native_observation(native,c["property"],c["specified"],blob) for c in row["calls"]]
                status=[base.assess(c,n) for c,n in zip(row["calls"],got,strict=True)]
                row.update(live_complete=all(s=="pass" for s in status),live_status=status,live_native=got)
            for c,n,s in zip(row["calls"],got,status,strict=True):
                if s!="pass":print(kind,row["id"],s,c,n)
        selected=[r for r in rows if r.get("native_complete",r.get("live_complete"))]
        if a.native_only: report={}
        elif kind=="specified": report=exact.chromium_run(a.chromium,rows,[])
        else:
            old=base.s.expected_name
            base.s.expected_name=base.name
            base.s.HELPERS=base.m.HELPERS
            try: report=base.s.chromium_run(a.chromium,rows,[])
            finally: base.s.expected_name=old
        verified=[]
        for r in rows:
            r["fresh_chromium"]=report.get(r["id"],{"status":"not_run"})
            if r["fresh_chromium"]["status"]=="match" and r.get("native_complete",r.get("live_complete")):verified.append(r["id"])
        out={"kind":kind,"revision":exact.REVISION,"denominator":40514,
             "native_sha256":hashlib.sha256(native.read_bytes()).hexdigest(),
             "chromium_sha256":exact.CHROME,"new_verified_ids":verified,"results":rows}
        (a.output/f"{kind}-transforms.json.gz").write_bytes(gzip.compress((json.dumps(out,sort_keys=True)+"\n").encode(),mtime=0))
        print(kind,len(selected),"native complete;",len(verified),"verified",flush=True)
if __name__=="__main__":main()
