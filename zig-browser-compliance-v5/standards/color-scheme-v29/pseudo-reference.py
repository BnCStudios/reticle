"""Pinned Chromium evidence of generated boxes in the exact frozen Dashboard.
No screenshots or raw response bodies written. CSSOM/CDP observations only.
"""
import argparse
from hashlib import sha256
import json
from pathlib import Path
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
BASE="https://getbootstrap.com"
DASH="/docs/5.3/examples/dashboard/"
RES={
    DASH:("new-dashboard.html","text/html","d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"),
    "/docs/5.3/dist/css/bootstrap.min.css":("bootstrap.min.css","text/css","9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"),
    DASH+"dashboard.css":("dashboard.css","text/css","36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d"),
}
PROPS=["content","display","visibility","opacity","box-sizing","position","width","height","margin-left","vertical-align","border-top-width","border-top-style","border-top-color","border-right-width","border-right-style","border-right-color","border-bottom-width","border-left-width","border-left-style","border-left-color"]

def observe(session, viewport):
    snap=session.send("DOMSnapshot.captureSnapshot",{"computedStyles":PROPS})
    doc=snap["documents"][0]
    strings=snap["strings"]
    layout,nodes=doc["layout"],doc["nodes"]
    ptype=nodes["pseudoType"]
    pseudo={i:strings[k] for i,k in zip(ptype["index"],ptype["value"])}
    bydoc={n:i for i,n in enumerate(layout["nodeIndex"])}
    output=[]
    for n,q in pseudo.items():
        if q not in ("before","after") or n not in bydoc:
            continue
        i=bydoc[n]
        # A node without a layout index can be display:contents. Find the
        # nearest laid-out ancestor and verify the pseudo itself has a box.
        parent=nodes["parentIndex"][n]
        j=parent
        while j not in bydoc and j>=0:
            j=nodes["parentIndex"][j]
        if j<0:
            continue
        st=dict(zip(PROPS,(strings[k] for k in layout["styles"][i])))
        if st["display"]=="none" or st["content"] in ("normal","none"):
            continue
        bounds=layout["bounds"][i]
        attrs=[strings[k] for k in nodes["attributes"][parent]]
        elem_attrs=dict(zip(attrs[::2],attrs[1::2]))
        output.append(dict(owner_tag=strings[nodes["nodeName"][parent]].lower(),
            owner_attrs={k:v for k,v in elem_attrs.items() if k in ["id","class","aria-label","type"]},
            owner_box=layout["bounds"][bydoc[j]],pseudo="::"+q,rect=bounds,computed=st,
            viewport_intersects=(bounds[0]+bounds[2]>0 and bounds[1]+bounds[3]>0 and
                bounds[0]<viewport and bounds[1]<800 and bounds[2]>0 and bounds[3]>0),
            backend_parent=nodes["backendNodeId"][parent],backend_pseudo=nodes["backendNodeId"][n]))
    session.send("DOM.enable")
    session.send("CSS.enable")
    session.send("DOM.getDocument")
    if output:
        mapping=session.send("DOM.pushNodesByBackendIdsToFrontend",{"backendNodeIds":[x["backend_parent"] for x in output]})["nodeIds"]
        for row,node_id in zip(output,mapping):
            del row["backend_parent"]
            pseudo_back=row.pop("backend_pseudo")
            pseudo_id=session.send("DOM.pushNodesByBackendIdsToFrontend",{"backendNodeIds":[pseudo_back]})["nodeIds"][0]
            rect_src="DOMSnapshot"
            if pseudo_id:
                model=session.send("DOM.getBoxModel",{"nodeId":pseudo_id})["model"]
                border=model["border"]
                xs,ys=border[::2],border[1::2]
                row["rect"]=[min(xs),min(ys),max(xs)-min(xs),max(ys)-min(ys)]
                rect_src="DOM.getBoxModel border quad"
            row["rect_source"]=rect_src
            x,y,w,h=row["rect"]
            row["viewport_intersects"]=x+w>0 and y+h>0 and x<viewport and y<800 and w>0 and h>0
            matches=session.send("CSS.getMatchedStylesForNode",{"nodeId":node_id})
            def relevant(match):
                rule=match["rule"]
                # Keep only selectors the engine says match this pseudo.
                selectors=rule["selectorList"]["selectors"]
                names=[selectors[i]["text"] for i in match["matchingSelectors"]]
                props={p["name"]:p["value"] for p in rule["style"]["cssProperties"]
                            if p.get("name") in PROPS and not p.get("disabled") and not p.get("implicit")}
                return dict(selectors=names,declarations=props)
            row["matched_relevant_css"]=[entry for p in matches.get("pseudoElements",[])
                if "::"+p["pseudoType"]==row["pseudo"] for match in p["matches"]
                if (entry:=relevant(match))["declarations"]]
    return output

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chromium",required=True,type=Path)
    parser.add_argument("--dashboard",required=True,type=Path)
    parser.add_argument("--output",required=True,type=Path)
    a=parser.parse_args()
    assert sha256(a.chromium.read_bytes()).hexdigest()==PIN
    routes={}
    for path,(name,kind,dig) in RES.items():
        data=(a.dashboard/name).read_bytes()
        assert sha256(data).hexdigest()==dig
        routes[BASE+path]=(data,kind)
    hits=[]
    def route(req):
        content=routes.get(req.request.url)
        if content is None: req.abort()
        else:
            hits.append(req.request.url)
            req.fulfill(status=200,body=content[0],content_type=content[1]+"; charset=UTF-8")
    observed=[]
    with sync_playwright() as pw:
        b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
            args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        for width in (767,1280):
            hits.clear()
            ctx=b.new_context(offline=True,java_script_enabled=False,color_scheme="light",
                service_workers="block",viewport={"width":width,"height":800})
            ctx.route("**/*",route)
            page=ctx.new_page()
            assert page.goto(BASE+DASH,wait_until="load").ok
            assert set(hits)==set(routes)
            rows=observe(ctx.new_cdp_session(page),width)
            observed.append(dict(width=width,height=800,generated_box_count=len(rows),
                    intersecting_viewport_count=sum(r["viewport_intersects"] for r in rows),boxes=rows))
            ctx.close()
        b.close()
    a.output.write_text(json.dumps(dict(scope="Pinned Chromium reference, frozen Dashboard exact assets, JavaScript off, closed offline routes, light preference; no Zig or raster comparison.",
        chromium_sha256=PIN,asset_sha256={BASE+k:v[2] for k,v in RES.items()},
        geometry_method="DOMSnapshot CDP layout nodes with pseudoType before/after and generated content; border quad via DOM.getBoxModel where available. No display:none subtrees have laid-out pseudo nodes. Viewport intersection uses positive-size boxes, not occlusion.",
        implications=["The universal rule-list member sets border-box on generated pseudo-elements as well as actual elements. Globally deleting pseudo members loses their styling and can change element geometry; dropping the whole list also loses the universal ordinary selector.",
                      "An empty-string content still generates a node. A zero CSS width/height may paint when borders make a nonzero layout box. Ignoring all pseudos or checking content truthiness would drop actual Bootstrap carets."],
        observations=observed),indent=2)+"\n")
    print([(v["width"],v["generated_box_count"],v["intersecting_viewport_count"]) for v in observed])

if __name__=="__main__":
    main()
