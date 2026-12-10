#!/usr/bin/env python3
"""Check actual fixed frame state selectors against stock Chromium."""
import argparse,hashlib,json,subprocess,tempfile
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
for key in ("candidate","baseline","chromium","out"):
    p.add_argument("--"+key,required=True,type=Path)
a=p.parse_args()
sha=lambda v:hashlib.sha256(v).hexdigest()
flags=["--certify-static","--fixed-first-frame","--standards-body-flow","--viewport","160","120"]
def raw(css, body):return ("<!doctype html><html><head><style>"+css+"</style></head><body>"+body+"</body></html>").encode()
def zig(bin, src, override=None):
    return subprocess.run([bin,"snapshot",*(flags if override is None else override)],input=src,capture_output=True,timeout=10)
css0="body{margin:0;background:white}.btn{width:90px;height:20px;background:#dc322f}"
fixture=("<input type=checkbox hidden checked class=btn-check><div class=btn id=checked></div>"
         "<div class='btn active' id=active></div><div class='btn show' id=show></div>"
         "<div class=btn id=held></div><div class=btn id=still></div>")
rule=(".btn-check:checked+.btn,.btn.active,.btn.show,.btn:first-child:active,:not(.btn-check)+.btn:active"
      "{background:#006633}")
cases=[
 ("independent-three-live-branches",css0+rule,fixture,True),
 ("pressed-and-focused",css0+".btn:first-child:active:focus-visible,:not(.btn-check)+.btn:active:focus-visible{background:lime}",fixture,False),
 ("pressed-and-hovered-list",css0+".btn:hover,.btn:active,.btn.active{background:olive}",fixture,False),
 ("pressed-alone-not-ancestor",css0+".btn:active{background:lime}",fixture,False),
]
neg=[
 ("no-fixed-press-proof",css0+rule,fixture,[x for x in flags if x!="--fixed-first-frame"]),
 ("has-autofocus",css0+rule,fixture+'<input hidden autofocus>',flags),
 ("negated-press-not-projected",css0+".btn:not(:active){background:lime}",fixture,flags),
 ("active-as-ancestor-unproven",css0+"body:active .btn{background:lime}",fixture,flags),
 ("pseudo-after-body-state-unproven",css0+".btn:active::before{background:lime}",fixture,flags),
 ("unsafe-prefix-never-pruned",css0+".btn.active,.btn:future-unsupported:active{background:lime}",fixture,flags),
 ("pseudo_function_never_pruned",css0+".btn.active,.btn:active(test){background:lime}",fixture,flags),
]
rows=[]
with tempfile.TemporaryDirectory() as t, sync_playwright() as w:
 t=Path(t)
 browser=w.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,headless=True)
 c=browser.new_context(offline=True,java_script_enabled=False,viewport={"width":160,"height":120},service_workers="block")
 for name,css,body,check_press in cases:
    src=raw(css,body)
    prior=zig(a.baseline,src)
    result=zig(a.candidate,src)
    if name!="pressed-and-focused": assert not prior.stdout and prior.returncode!=0,(name,prior.stderr)
    assert result.returncode==0,(name,result.stderr)
    response=json.loads(result.stdout)
    proof=response["certificate"]
    assert proof.get("selector_branches_pruned_for_initial_press",0)+proof.get("rules_requiring_initial_press_absence",0)+proof.get("rules_requiring_initial_focus_absence",0)>0
    page=c.new_page()
    page.route("**/*",lambda r:r.fulfill(status=200,content_type="text/html",body=src) if r.request.url=="https://fixture.invalid/" else r.abort())
    assert page.goto("https://fixture.invalid/").ok
    page.mouse.move(150,110)
    observe="()=>Object.fromEntries([...document.querySelectorAll('.btn')].map(e=>[e.id,[getComputedStyle(e).backgroundColor,e.matches(':active')]]))"
    normal=page.evaluate(observe)
    assert not any(b[1] for b in normal.values()),normal
    cr=t/"chromium.png"
    page.screenshot(path=cr)
    live=None
    if check_press:
        assert len({normal[x][0] for x in ["checked","active","show"]}) == 1 and normal["held"][0] != normal["active"][0],normal
        page.mouse.move(10,65)
        page.mouse.down()
        try:
            live=page.evaluate(observe)
            assert live["held"]==[normal["active"][0],True] and live["still"]==normal["still"],live
        finally:
            page.mouse.up()
        assert page.evaluate(observe)==normal
    page.close()
    svg=t/"native.svg"
    png=t/"native.png"
    svg.write_text(response["svg"])
    subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page","--export-width=160","--export-height=120",f"--export-filename={png}"],check=True,capture_output=True,timeout=10)
    left=Image.open(cr).convert('RGB').tobytes()
    right=Image.open(png).convert('RGB').tobytes()
    assert left==right,(name,normal,sha(left),sha(right))
    rows.append(dict(name=name,html_sha=sha(src),native_rgb_sha=sha(right),chromium_rgb_sha=sha(left),normal=normal,held=live,certificate=response["certificate"]))
 browser.close()
refusals={}
for name,css,body,opts in neg:
    result=zig(a.candidate,raw(css,body),opts)
    assert result.returncode!=0 and not result.stdout,(name,result.stderr)
    refusals[name]=result.stderr.decode().splitlines()[0]
a.out.write_text(json.dumps(dict(rows=rows,refusals=refusals,candidate_sha=sha(a.candidate.read_bytes()),chromium_sha=sha(a.chromium.read_bytes()),baseline_sha=sha(a.baseline.read_bytes())),indent=2,sort_keys=True)+"\n")
