"""Authored CSSOM holdouts for mixed declaration state; no official credit."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright

CHROMIUM="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"

def probe(binary,request):
    cp=subprocess.run([str(binary)],input=json.dumps(request).encode(),capture_output=True,check=True,timeout=5)
    assert not cp.stderr
    return json.loads(cp.stdout)

def seq(css,props,mutate=(),serialize=True):
    actions=[dict(action="text",value=css)]
    for t in mutate:
        actions.append(dict(action="remove",property=t[0]) if len(t)==1 else dict(action="set",property=t[0],value=t[1],priority=t[2] if len(t)==3 else ""))
    return dict(actions=actions,props=props.split(),serialize=serialize)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for x in ("native","chromium","output"):p.add_argument("--"+x,type=Path,required=True)
    a=p.parse_args()
    assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()==CHROMIUM
    rows=[
        seq("border:1px solid red; background:blue; outline:blue dotted 2px; list-style:inside circle; border-radius:1px 2px / 3px 4px",
            "border border-top-color border-image-source background background-image background-color outline outline-color list-style list-style-image list-style-type border-radius border-top-right-radius"),
        seq("border:medium none currentcolor", "border border-width border-color border-image"),
        seq("border:4px dashed; border-left:2px solid green", "border border-left border-width border-style border-color",serialize=False),
        seq("border-left:2px dashed red; border-right:3px solid blue", "border border-left border-right"),
        seq("outline:2px", "outline outline-color outline-style outline-width"),
        seq("outline:auto", "outline outline-color outline-style outline-width"),
        seq("outline-color:papayawhip; outline-style:solid; outline-width:2px", "outline outline-color outline-style outline-width"),
        seq("list-style:none", "list-style list-style-type list-style-image list-style-position"),
        seq("list-style:outside none disc", "list-style list-style-type list-style-image list-style-position"),
        seq("list-style:inside outside", "list-style list-style-type list-style-image list-style-position"),
        seq("border-radius: 1px 2px 3px / 5% 6% 7% 8%", "border-radius border-top-left-radius border-top-right-radius border-bottom-left-radius"),
        seq("background:blue; background-color:darkorange", "background background-image background-color"),
        seq("background:none; background-color:lime; outline:black solid 1px", "background background-color outline"),
        seq("all:revert; direction:rtl; --Menu: a", "all direction --Menu",serialize=True),
        seq("border:initial !important; border-left:inherit", "border border-bottom-width border-left",serialize=False),
        seq("border:initial !important", "border border-bottom-width border-image-source",mutate=[("border-top","inherit")],serialize=False),
        seq("border:initial !important", "border border-bottom-width border-image-source",mutate=[("border",)]),
        seq("container: Card / inline-size", "container container-name container-type"),
        seq("container: Card / inline-size", "container container-name container-type",mutate=[("container-type","size")]),
        seq("flex-flow: column wrap", "flex-flow flex-direction flex-wrap"),
        seq("flex-flow: row nowrap", "flex-flow flex-direction flex-wrap"),
        seq("color:blue; @media (width:16px) { .x { color:#123; }} color:red", "color"),
        seq("color:blue; &.x {color:green;} color:red; width:12px", "color width"),
        seq("/* first */ color /* trivia */ : red ! /* prio */ important; width:4px", "color width"),
        seq("padding:1px; padding-inline:3px", "padding padding-inline padding-top padding-inline-start",mutate=[("padding-top","1px")]),
    ]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(a.chromium), headless=True,chromium_sandbox=True,args=[
            "--disable-background-networking","--disable-sync","--no-first-run","--no-default-browser-check",
            "--host-resolver-rules=MAP * ~NOTFOUND"])
        with browser.new_context(service_workers="block") as ctx:
            ctx.route("**/*",lambda r:r.abort())
            page=ctx.new_page()
            page.set_content("<!doctype html><div id='fixture'></div>")
            for row in rows:
                ref=page.evaluate("""r=>{ const s=document.getElementById('fixture').style;
                  for (const a of r.actions) {
                    if(a.action==='text') s.cssText=a.value;
                    else if(a.action==='remove') s.removeProperty(a.property);
                    else s.setProperty(a.property,a.value,a.priority);
                  }
                  return {cssText:s.cssText,props:Object.fromEntries(r.props.map(p=>[p,[s.getPropertyValue(p),s.getPropertyPriority(p)]]))};
                }""",row)
                native_base=dict(op="declarations",decl_actions=row["actions"])
                got={}
                for name in row["props"]:
                    result=probe(a.native,dict(native_base,property=name))
                    if result["status"]!="valid":got[name]={"status":result["status"]}
                    else:got[name]=[result["text"],result["priority"]]
                actual=dict(props=got)
                if row["serialize"]:
                    result=probe(a.native,dict(native_base,serialization=True))
                    actual["cssText"]=result["css_text"] if result["status"]=="valid" else {"status":result["status"]}
                row["native"]=actual
                row["chromium"]=ref
                row["match"]=all(ref[k]==v for k,v in actual.items())
                if not row["match"]: print(json.dumps(row),flush=True)
        browser.close()
    result=dict(chromium_sha256=CHROMIUM,native_sha256=hashlib.sha256(a.native.read_bytes()).hexdigest(),
        authored_count=len(rows),matches=sum(r["match"] for r in rows),observed_rows=rows)
    a.output.write_bytes(gzip.compress((json.dumps(result,sort_keys=True)+"\n").encode(),mtime=0))
    print(f'{result["matches"]}/{len(rows)} authored controls')
if __name__=="__main__":main()
