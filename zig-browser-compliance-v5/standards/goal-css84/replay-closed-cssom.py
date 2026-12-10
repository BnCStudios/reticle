"""Closed single-property CSSOM WPT fixtures from the full CSS inventory."""
import argparse, gzip, hashlib, importlib.util, json, re, sys
from pathlib import Path
from collections import Counter
import helper_matrix
import env_witness

def load(name, path):
    spec=importlib.util.spec_from_file_location(name,path)
    m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
    return m


# Pure CSSOM serialization fixtures may contain these deliberately synthetic
# reference URLs. The unchanged pinned browser harness blocks all requests
# other than the original and exact scripts, even attempted image requests.
# URLs outside these non-secret, hard-coded fixture spellings still fail closed.
EXPECTED_IMAGE_URL = re.compile(r'url\((["\'])(?:picture\.svg|https://(?:www\.)?example\.com/(?:picture\.svg)?|https://example\.com)\1\)',re.I)
class ClosedValuePolicy:
    def __init__(self, underlying):
        self.underlying=underlying
    def search(self, text):
        return self.underlying.search(EXPECTED_IMAGE_URL.sub("",text))
def checked_image_resources(rows):
    for case in rows:
        if any(EXPECTED_IMAGE_URL.search(raw) for raw in [case.get("value",case.get("specified")),*case["expected"]]) and case["property"] not in {"content","list-style","list-style-type","list-style-image"}:
            raise ValueError("synthetic_image_resource_property")
    return rows
def main():
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ("standards","corpus-root","ledger","specified","computed","chromium","output"):
        p.add_argument("--"+arg,type=Path,required=True)
    p.add_argument("--native-only",action="store_true")
    p.add_argument("--baseline-context",action="store_true",help="Do not add fields unavailable in the v83 probe.")
    p.add_argument("--retain-within",action="store_true",
                   help="Select previously credited rows in the same closed envelope; native diagnostics only.")
    p.add_argument("--pick",type=Path)
    p.add_argument("--measure-native-gaps",action="store_true",help="Also run Chromium for admitted native-incomplete originals.")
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
    from html5lib import parse as parse_html
    from manifest.sourcefile import SourceFile
    exact.URL=ClosedValuePolicy(exact.URL)
    base.m.s.URL=ClosedValuePolicy(base.m.s.URL)
    exact.NAME = re.compile(r"[-a-z][a-z0-9-]*\Z")
    base.m.PROP_RE = exact.NAME
    picks=None
    if a.pick:
        raw_picks=a.pick.read_text().splitlines()
        assert raw_picks and all(path.startswith("/css/") for path in raw_picks)
        picks={path[1:] for path in raw_picks}
        assert len(picks)==len(raw_picks), "canonical official fixture IDs must be unique"
    stats=Counter()
    def project(body,kind):
        reader=exact.parse_calls if kind=="specified" else base.m.parse_script
        try:
            rows=reader(body)
            return checked_image_resources(rows),False
        except (exact.Refusal,base.m.Refusal):
            raw_calls=helper_matrix.project(body,exact.str_lit)
            projected=[]
            for name,args in raw_calls:
                valid_family= name in ({"test_valid_value","test_invalid_value"} if kind=="specified" else {"test_computed_value"})
                if not valid_family or len(args)<2:raise ValueError("mixed_helper_family")
                # Pinned parsing-testcommon.js only consumes the first two
                # parameters of the invalid helper. Admit ignored strings,
                # not expressions that could have JS side effects.
                if name=="test_invalid_value" and len(args)>2:
                    if not all(isinstance(x,str) for x in args[2:]):raise ValueError("invalid_helper_surplus")
                    args=args[:2]
                if name=="test_computed_value":
                    while len(args)>2 and args[-1] is helper_matrix.MISSING:args=args[:-1]
                if any(not isinstance(x,(str,tuple)) for x in args):raise ValueError("helper_non_literal_types")
                invocation=name+"("+",".join(json.dumps(x,ensure_ascii=False) for x in args)+");"
                projected.extend(reader(invocation))
            return checked_image_resources(projected),True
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
                bodies=[project(body,kind) for body in f.scripts]
                calls=[call for group,_ in bodies for call in group]
                helpers=f.helpers
                row={}
            else:
                kind="computed"
                if b"test_computed_value" not in raw:
                    stats["not_closed_cssom_helper_family"]+=1
                    continue
                f=base.m.Fixture(raw)
                bodies=[project(body,kind) for body in f.inline]
                calls=[call for group,_ in bodies for call in group]
                # Project explicit author styles only. The native computation
                # recognizes definite px content widths, not imagined layout.
                admitted=base.m.SIMPLE_SETUP
                base.m.SIMPLE_SETUP={"font-size","container-type","width","height"} | ({"display"} if all(c["property"]=="content" for c in calls) else set())
                try: setup,_=base.m.static_context(f.setup)
                finally: base.m.SIMPLE_SETUP=admitted
                assert all((d["property"] not in {"container-type","width"} or
                           ((d["selector"][1:] in f.target_ancestry or (d["property"]=="width" and d["selector"]=="#target")) and
                            (d["value"] in {"size","inline-size","normal"} if d["property"]=="container-type"
                              else re.fullmatch(r"[0-9]+(?:\.[0-9]+)?px",d["value"])))) for d in setup)
                if any(d["property"]=="display" and (d["selector"]!="#target" or d["value"]!="none") for d in setup):
                    raise ValueError("unproved_nonpainting_content_target")
                row={"target_tag":f.target_tag,"target_parent":f.target_parent,"target_ancestry":f.target_ancestry,"setup":setup}
                row["context"]=base.case_context(row)
                if any("sibling-" in c["specified"].lower() for c in calls):
                    # This pinned helper only rewrites style; fixture grammar
                    # guarantees no activity that mutates the element roster.
                    tree=parse_html(raw.decode("utf-8"),treebuilder="etree",namespaceHTMLElements=False)
                    owners=[parent for parent in tree.iter() if any(ch.get("id")=="target" for ch in parent)]
                    if len(owners)!=1:raise ValueError("unproved_sibling_roster")
                    children=[e for e in owners[0] if isinstance(e.tag,str)]
                    matches=[i+1 for i,e in enumerate(children) if e.get("id")=="target"]
                    if len(matches)!=1:raise ValueError("unproved_sibling_index")
                    row["context"].update(target_sibling_count=len(children),target_sibling_index=matches[0])
                helpers=f.external
            assert calls
            # The public computed probe is a fresh target. Mixed setter state
            # might reach the same longhands without writing the same name.
            properties={c["property"] for c in calls}
            independent_insets={"inset-block-start","inset-block-end","inset-inline-start","inset-inline-end"}
            independent_grid={"grid-area","grid-row","grid-column","grid-row-start","grid-row-end","grid-column-start","grid-column-end"}
            if kind=="computed" and len(properties)!=1 and not properties<=independent_insets and not properties<=independent_grid:
                raise ValueError("mixed_target_state")
            row["matrix_projection"]=any(matrix for _,matrix in bodies)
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
        "color":"red",
        "font":"16px serif",
        "font-variant":"small-caps",
        "font-variant-alternates":"stylistic(flowing)",
        "list-style":"square",
        "list-style-type":"disc",
        "list-style-image":"none",
        "content":"counter(example)",
        "quotes":"auto",
        "outline":"blue solid 4px",
        "outline-offset":"5px",
        "margin-bottom":"10px",
        "padding-bottom":"10px",
        "transition-property":"opacity",
        "view-transition-name":"card",
        "will-change":"transform",
        "font-palette":"palette-mix(in srgb, --first, --second)",
        "inset-block-start":"1px", "inset-inline-start":"1px",
        "inset-block-end":"1px", "inset-inline-end":"1px",
        "inset-block":"1px", "inset-inline":"1px",
        "grid-row":"auto", "grid-column":"auto", "grid-area":"auto",
        "grid-column-start":"auto", "grid-column-end":"auto", "grid-row-start":"auto", "grid-row-end":"auto",
    }
    positive={}
    for index,(name,value) in enumerate(sorted(positive_values.items())):
        id=f"/authored/positive-property-{index}.html"
        header="<!doctype html>"+''.join('<script src="'+path+'"></script>' for path in exact.HELPERS)
        code="test_valid_value("+",".join(json.dumps(x) for x in [name,value])+");"
        raw=(header+"<script>"+code+"</script>").encode()
        positive[name]={"id":id,"source":raw,"calls":exact.parse_calls(code),"helpers":list(exact.HELPERS)}
    safe_area = None
    if not a.baseline_context and any(c["property"] in {"margin","margin-top","margin-right","margin-bottom","margin-left"} and
               "env(" in c["specified"].lower() for r in reports["computed"] for c in r["calls"]):
        safe_area=env_witness.measure(a.chromium)
    for kind, rows in reports.items():
        native=getattr(a,kind).resolve(strict=True)
        for row in rows:
            if kind=="specified":
                got=[exact.native_query(native,(c["property"],c["value"])) for c in row["calls"]]
                status=[exact.assess(c,n) for c,n in zip(row["calls"],got,strict=True)]
                row.update(native_complete=all(s=="pass" for s in status),status=status,live=got)
            else:
                if safe_area is not None and any(c["property"] in {"margin","margin-top","margin-right","margin-bottom","margin-left"} and
                   "env(" in c["specified"].lower() for c in row["calls"]):
                    assert [row["context"]["viewport_width"],row["context"]["viewport_height"]]==safe_area["viewport"]
                    row["context"]["safe_area_css_px"]=safe_area["safe_area_css_px"]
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
        elif kind=="specified": report=exact.chromium_run(a.chromium,rows if a.measure_native_gaps else selected,authored)
        else:
            old=base.s.expected_name
            base.s.expected_name=base.name
            base.s.HELPERS=base.m.HELPERS
            try: report=base.s.chromium_run(a.chromium,rows if a.measure_native_gaps else selected,authored)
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
             "safe_area_witness":safe_area,"inventory_sha256":inventory_sha,"native_sha256":hashlib.sha256(native.read_bytes()).hexdigest(),
             "chromium_sha256":exact.CHROME,"prior_sha256":hashlib.sha256(ledger_source).hexdigest(),
             "population_at_predecessor":ledger["verified"],"discovery":dict(stats),"authored_controls":{r["id"]:report.get(r["id"]) for r in authored},"proved_property":proved_property,"new_verified_ids":sorted(verified),"results":rows}
        (a.output/f"{kind}-candidate.json.gz").write_bytes(gzip.compress((json.dumps(out,sort_keys=True)+"\n").encode(),mtime=0))
        print(kind,len(selected),"native complete;",len(verified),"verified",flush=True)
if __name__=="__main__":main()
