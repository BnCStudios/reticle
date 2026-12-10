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
        seq("background-position: right 10% center, bottom 13px left 3em", "background-position background-position-x background-position-y"),
        seq("background-position: right 10% center, bottom 13px left 3em", "background-position background-position-x background-position-y",mutate=[("background-position-y","right 32px")]),
        seq("background-position-x: 30px, 40px; background-position-y: 70px", "background-position background-position-x background-position-y"),
        seq("background-position:left 10px top 30px !important; background-position-x:left 12px", "background-position background-position-x background-position-y"),
        seq("background-position:revert-layer; color:gray", "background-position background-position-x background-position-y",mutate=[("background-position","left 32px 23%")]),
        seq("background-position: top right; background-repeat: space repeat, no-repeat repeat", "background-position background-position-x background-position-y background-repeat",mutate=[("background-position",)]),
        seq("background: url(icon.png) bottom 2em right 16% / 30px 50% round", "background-position background-position-x background-position-y background-size background-repeat",serialize=False),
        seq("background: linear-gradient(red, green) center center; background-position: top", "background-position background-position-x background-position-y background-size",serialize=False),
        seq("background: linear-gradient(red, green) center center; background-position-x: right 6px", "background-position background-position-x background-position-y background-size",serialize=False),
        seq("background: coral; background-position-y:100%", "background-position background-position-x background-position-y",serialize=False),
        seq("background-position: left 12px top 14px; background-position-y: initial", "background-position background-position-x background-position-y"),
    ]
    rows.append(seq("background-image: linear-gradient(red,blue), none; background-position-x: 10px, 20px; background-position-y: bottom 12px",
                    "background-position background-position-x background-position-y",serialize=False))
    rows.append(seq("background-image: linear-gradient(red,blue), none; background-position-x: 10px, 20px; background-position-y: 12px",
                    "background-position background-position-x background-position-y",serialize=False))
    for row in rows:
        # Explicit context identical to a fresh empty div in this page.
        row["compute"] = True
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
                  const result={cssText:s.cssText,props:Object.fromEntries(r.props.map(p=>[p,[s.getPropertyValue(p),s.getPropertyPriority(p)]]))};
                  if(r.compute) result.computed=getComputedStyle(document.getElementById('fixture')).backgroundPosition;
                  return result;
                }""",row)
                native_base=dict(op="declarations",decl_actions=row["actions"])
                got={}
                for name in row["props"]:
                    result=probe(a.native,dict(native_base,property=name))
                    if result["status"]!="valid":got[name]={"status":result["status"]}
                    else:got[name]=[result["text"],result["priority"]]
                actual=dict(props=got)
                if row["compute"]:
                    result=probe(a.native,dict(native_base,property="background-position",position_context=dict(em=16,rem=16)))
                    actual["computed"]=result["text"] if result["status"]=="valid" else {"status":result["status"]}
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
