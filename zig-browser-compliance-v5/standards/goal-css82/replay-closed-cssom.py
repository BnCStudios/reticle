"""Closed single-property CSSOM WPT fixtures from the full CSS inventory."""
import argparse, gzip, hashlib, importlib.util, json, re, sys
from pathlib import Path
from collections import Counter

def load(name, path):
    spec=importlib.util.spec_from_file_location(name,path)
    m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
    return m

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ("standards","corpus-root","ledger","specified","computed","chromium","output"):
        p.add_argument("--"+arg,type=Path,required=True)
    p.add_argument("--native-only",action="store_true")
    p.add_argument("--retain-within",action="store_true",
                   help="Select previously credited rows in the same closed envelope; native diagnostics only.")
    p.add_argument("--pick",type=Path)
    a=p.parse_args()
    if a.retain_within and not a.native_only:
        p.error("Retained diagnostic uses --native-only; no previously credited rows are rescored.")
    exact=load("exact",a.standards/"goal-css47/cssom-exact.py")
    base=load("computed_exact",a.standards/"goal-css47/computed-exact.py")
    root=a.corpus_root.resolve(strict=True)
    source=root/"wpt-css-corpus-v12"/("wpt-"+exact.REVISION)
    for m in [exact,base.s]:
        m.SOURCE=source
        m.TREE=root/"chromium-reference-local/wpt-official-v7/source"
        m.INV=root/"wide-conformance-v16/css-inventory-v15.json"
    blobs=exact.git_blobs(exact.TREE)
    inventory_raw=exact.INV.read_bytes()
    inv=json.loads(inventory_raw)
    ledger_source=a.ledger.read_bytes()
    ledger=json.loads(ledger_source)
    inventory_sha=hashlib.sha256(inventory_raw).hexdigest()
    assert inventory_sha==ledger["inventory_sha256"]=="46753f0c92ffbe58c0420f59cb117b947eb6016cf68b966364a7457b49616737"
    previous=set(ledger["verified_urls"])
    assert len(previous)==ledger["verified"] and ledger["denominator"]==40514 and ledger["revision"]==exact.REVISION
    assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()==exact.CHROME
    sys.path.insert(0,str(source/"tools")); import localpaths
    from manifest.sourcefile import SourceFile
    exact.NAME = re.compile(r"[-a-z][a-z0-9-]*\Z")
    base.m.PROP_RE = exact.NAME
    picks=None
    if a.pick:
        raw_picks=a.pick.read_text().splitlines()
        assert raw_picks and all(path.startswith("/css/") for path in raw_picks)
        picks={path[1:] for path in raw_picks}
        assert len(picks)==len(raw_picks), "canonical official fixture IDs must be unique"
    stats=Counter()
    def computed_calls(body):
        return base.m.parse_script(body)
    reports={k:[] for k in ["specified","computed"]}
    for file in inv["files"]:
        path=file["path"]
        if file["type"]!="testharness" or (("/"+path in previous) != a.retain_within) or not path.startswith("css/") or (picks is not None and path not in picks): continue
        if not path.endswith(".html"):
            stats["non-html"]+=1
            continue
        stats["uncredited_html_source"]+=1
        raw=exact.verified_bytes(source/path,blobs[path])
        manifest_type, variants=SourceFile(str(source),path,"/",hash=blobs[path][1],contents=raw).manifest_items()
        if manifest_type!="testharness" or [v.url for v in variants]!=["/"+path]:
            stats["not_single_ordinary_variant"]+=1
            continue
        ident={"id":"/"+path,"path":path,"blob":blobs[path][1],"sha256":hashlib.sha256(raw).hexdigest()}
        assert (ident["id"] in previous)==a.retain_within
        try:
            if b"test_valid_value" in raw or b"test_invalid_value" in raw:
                kind="specified"
                f=exact.Fixture(raw)
                calls=[c for body in f.scripts for c in exact.parse_calls(body)]
                helpers=f.helpers
                row={}
            else:
                kind="computed"
                if b"test_computed_value" not in raw:
                    stats["not_closed_cssom_helper_family"]+=1
                    continue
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
            assert calls
            # The public computed probe is a fresh target. Mixed setter state
            # might reach the same longhands without writing the same name.
            if kind=="computed" and len({c["property"] for c in calls})!=1:
                raise ValueError("mixed_target_state")
        except (AssertionError, ValueError, KeyError) as e:
            stats["envelope_refused:"+str(e)]+=1
            print("envelope_refused",path,type(e).__name__,str(e))
            continue
        row.update(ident,helpers=helpers,calls=calls,properties=sorted({c["property"] for c in calls}))
        reports[kind].append(row)
    if picks is not None:
        assert {r["path"] for rows in reports.values() for r in rows} == picks, "picked original missing from closed envelope"
    # Exact invalid-only fixture evidence requires a positive known-good
    # value for each property in both engines. Rejection of unknown property
    # values alone cannot verify that property's grammar.
    positive_values={
        "animation-timing-function":"ease",
        "transition-timing-function":"ease",
        "image-rendering":"auto",
        "text-box":"normal",
        "text-box-edge":"auto",
        **{f"border-{side}-radius":"1px" for side in ("block-start","block-end","inline-start","inline-end","top","right","bottom","left")},
        "display-visibility":"normal",
        "grid-lanes-pack":"normal",
    }
    positive={}
    for index,(name,value) in enumerate(sorted(positive_values.items())):
        id=f"/authored/positive-property-{index}.html"
        header="<!doctype html>"+''.join('<script src="'+path+'"></script>' for path in exact.HELPERS)
        code="test_valid_value("+",".join(json.dumps(x) for x in [name,value])+");"
        raw=(header+"<script>"+code+"</script>").encode()
        positive[name]={"id":id,"source":raw,"calls":exact.parse_calls(code),"helpers":list(exact.HELPERS)}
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
        authored=exact.authored()+list(positive.values()) if kind=="specified" else base.controls()
        proved_property={}
        if a.native_only: report={}
        elif kind=="specified": report=exact.chromium_run(a.chromium,selected,authored)
        else:
            old=base.s.expected_name
            base.s.expected_name=base.name
            base.s.HELPERS=base.m.HELPERS
            try: report=base.s.chromium_run(a.chromium,selected,authored)
            finally: base.s.expected_name=old
        if not a.native_only:
            controls=exact.authored() if kind=="specified" else base.controls()
            def guarded(r):
                ref=report[r["id"]]
                return (ref["complete_names"] and ref["all_requests_expected"] and ref["harness_status"]==0 and
                        (ref["status"]=="match")==r.get("pass_expected",r.get("should_match")))
            assert all(guarded(row) for row in controls)
            for row in controls:
                if kind=="specified":
                    native_ok=all(exact.assess(c,exact.native_query(native,(c["property"],c["value"])))=="pass" for c in row["calls"])
                else:
                    ctx=json.dumps(row["context"],sort_keys=True,separators=(",",":")).encode()
                    native_ok=all(base.assess(c,base.native_observation(native,c["property"],c["specified"],ctx))=="pass" for c in row["calls"])
                assert native_ok==row.get("pass_expected",row.get("should_match"))
            if kind=="specified":
                for name,row in positive.items():
                    case=row["calls"][0]
                    native_ok=exact.assess(case,exact.native_query(native,(case["property"],case["value"])))=="pass"
                    witness=report[row["id"]]
                    proved_property[name]={"value":case["value"],"native_accepts":native_ok,"chromium":witness}
        verified=[]
        for r in rows:
            r["fresh_chromium"]=report.get(r["id"],{"status":"not_run"})
            if r["fresh_chromium"]["status"]!="match" or not r.get("native_complete",r.get("live_complete")): continue
            if kind=="specified":
                valid={c["property"] for c in r["calls"] if c["accepted"]}
                unsupported=[name for name in r["properties"] if name not in valid and
                             (name not in proved_property or not proved_property[name]["native_accepts"] or
                              proved_property[name]["chromium"]["status"]!="match")]
                if unsupported:
                    r["credit_withheld"]="invalid-only fixture without positive support: "+", ".join(unsupported)
                    continue
            verified.append(r["id"])
        out={"kind":kind,"revision":exact.REVISION,"denominator":40514,
             "inventory_sha256":inventory_sha,"native_sha256":hashlib.sha256(native.read_bytes()).hexdigest(),
             "chromium_sha256":exact.CHROME,"prior_sha256":hashlib.sha256(ledger_source).hexdigest(),
             "population_at_predecessor":ledger["verified"],"discovery":dict(stats),"authored_controls":{r["id"]:report.get(r["id"]) for r in authored},"proved_property":proved_property,"new_verified_ids":sorted(verified),"results":rows}
        (a.output/f"{kind}-candidate.json.gz").write_bytes(gzip.compress((json.dumps(out,sort_keys=True)+"\n").encode(),mtime=0))
        print(kind,len(selected),"native complete;",len(verified),"verified",flush=True)
if __name__=="__main__":main()
