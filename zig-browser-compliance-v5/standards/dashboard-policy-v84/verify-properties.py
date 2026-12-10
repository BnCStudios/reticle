#!/usr/bin/env python3
"""Compare authored marker-free, pointer and relative alignment frames."""
import argparse,hashlib,json,subprocess,tempfile
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
for k in ("candidate","baseline","chromium","ahem-css","ahem-font","regular-font","out"):
    p.add_argument("--"+k,required=True,type=Path)
a=p.parse_args()
sha=lambda v:hashlib.sha256(v).hexdigest()
font_css=a.ahem_css.read_bytes()
font=a.ahem_font.read_bytes()
flags=["--certify-static","--fixed-first-frame","--standards-body-flow","--viewport","160","120"]
regular="body{margin:0;background:white}"
button="button{display:block;width:40px;height:20px;border:0;background:#009977;padding:0}"
fixtures=[
 ("noninteractive-painted",regular+button+"button{pointer-events:none}","<button></button>",False,[]),
 ("inherited-with-an-explicit-override",regular+button+"body{pointer-events:none}.active{pointer-events:auto}","<button></button><button class=active></button>",False,[20]),
 ("variable-pointer-none",regular+button+"body{--hits:none}button{pointer-events:var(--hits,auto)}","<button></button>",False,[]),
 ("marker-free-blocks",regular+"ul{display:block;margin:0;padding:0;list-style:none}li{margin:0;height:20px;width:50px;background:red}li+li{background:blue}","<ul><li></li><li></li></ul>",False,[]),
 ("marker-free-blocks-text",regular+"ul{display:block;margin:0;padding:0;list-style:none;font:20px/24px Ahem}li{margin:0;background:#00bbaa;width:60px}li+li{background:#bbaa00}","<ul><li>AB</li><li>CD</li></ul>",True,[]),
 ("relative-vertical-align-em",regular+"main{font:20px/32px Ahem;margin:0;display:block}span{vertical-align:.25em}","<main>A<span>B</span>C</main>",True,[]),
 ("relative-vertical-align-negative-rem",regular+"main{font:20px/32px Ahem;margin:0;display:block}span{vertical-align:-.3125rem}","<main>A<span>B</span>C</main>",True,[]),
 ("isolated-top-aligned-inline-flex",regular+"body{line-height:0}main{display:inline-flex;vertical-align:top;width:80px;gap:4px;background:#f0f0f0}div{width:30px;height:20px;background:red}div+div{height:24px;background:blue}","<main><div></div><div></div></main>",False,[]),
 ("relative-vertical-align-deferred",regular+"main{font:20px/32px Ahem;margin:0;display:block;--lift:.25em}span{vertical-align:var(--lift)}","<main>A<span>B</span>C</main>",True,[]),
]
negative=[
 ("inline-flex-neighbor-requires-real-line-formatting",regular+"body{line-height:0}main{display:inline-flex;vertical-align:top;width:80px}div{width:30px;height:20px;background:red}","<main><div></div></main><span>Inline neighbor</span>",False,False),
 ("nested-inline-flex-should-not-be-aliased",regular+"body{line-height:0}section{display:flex}main{display:inline-flex;vertical-align:top;width:80px}div{width:30px;height:20px;background:red}","<section><main><div></div></main></section>",False,False),
 ("pointer-outside-fixed-scope",regular+button+"button{pointer-events:none}","<button></button>",False,True),
 ("pointer-svg-grammar-not-admitted",regular+button+"button{pointer-events:visiblePainted}","<button></button>",False,False),
 ("radio-selection-is-unproved",regular+".item{width:50px;height:20px;background:red}input:checked+.item{background:blue}","<input hidden type=radio checked><div class=item></div>",False,False),
 ("no-marker-proof-for-missing-own-box-reset",regular+"ul{list-style:none}li{width:30px;height:20px;background:red}","<ul><li></li></ul>",False,False),
 ("visible-generated-caret-unmodeled",regular+"main{display:block;width:40px;height:20px}main::after{display:inline-block;content:'';border-top:4px solid red;border-left:4px solid transparent;border-right:4px solid transparent;vertical-align:.255em}","<main></main>",False,False),
]
def raw(css,body,ahem=False):
    link='<link rel="stylesheet" href="/fonts/ahem.css">' if ahem else ""
    return ("<!doctype html><html><head>"+link+"<style>"+css+"</style></head><body>"+body+"</body></html>").encode()
def native(bin,src,ahem,nonfixed=False):
    args=flags.copy()
    if ahem or nonfixed: args.remove("--fixed-first-frame")
    if ahem: args.extend(["--font-regular",a.regular_font,"--wpt-ahem-css",a.ahem_css,"--wpt-ahem-font",a.ahem_font])
    return subprocess.run([bin,"snapshot",*args],input=src,capture_output=True,timeout=12)
rows=[]
with tempfile.TemporaryDirectory() as t, sync_playwright() as w:
 t=Path(t)
 browser=w.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,headless=True)
 c=browser.new_context(offline=True,java_script_enabled=False,viewport={"width":160,"height":120},service_workers="block")
 for name,css,body,ahem,actions in fixtures:
    src=raw(css,body,ahem)
    prior=native(a.baseline,src,ahem)
    result=native(a.candidate,src,ahem)
    if name!="relative-vertical-align-deferred": assert prior.returncode!=0 and not prior.stdout,(name,prior.stderr)
    assert result.returncode==0,(name,result.stderr)
    output=json.loads(result.stdout)
    assert [x["rect"]["y"] for x in output["actions"]]==actions,(name,output["actions"])
    page=c.new_page()
    def deliver(r):
        asset={"https://fixture.invalid/":(src,"text/html"),"https://fixture.invalid/fonts/ahem.css":(font_css,"text/css"),
           "https://fixture.invalid/fonts/Ahem.ttf":(font,"font/ttf")}.get(r.request.url)
        if asset: r.fulfill(status=200,content_type=asset[1],body=asset[0])
        else:r.abort()
    page.route("**/*",deliver)
    assert page.goto("https://fixture.invalid/").ok
    if ahem: assert page.evaluate("document.fonts.ready.then(()=>document.fonts.check('20px Ahem'))")
    got=page.evaluate("""()=>[...document.querySelectorAll('button')].filter(e=>{const r=e.getBoundingClientRect();return document.elementFromPoint(r.x+3,r.y+3)===e}).map(e=>e.getBoundingClientRect().y)""")
    assert got==actions,(name,got,actions)
    cr=t/"chromium.png"
    page.screenshot(path=cr)
    page.close()
    svg=t/"native.svg"
    png=t/"native.png"
    svg.write_text(output["svg"])
    subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page","--export-width=160","--export-height=120",f"--export-filename={png}"],check=True,capture_output=True,timeout=10)
    left=Image.open(cr).convert('RGB').tobytes()
    right=Image.open(png).convert('RGB').tobytes()
    assert left==right,(name,sha(left),sha(right),sum(l!=r for l,r in zip(left,right)))
    rows.append(dict(name=name,html_sha=sha(src),native_rgb_sha=sha(right),chromium_rgb_sha=sha(left),native_actions=actions,chromium_hits=got))
 browser.close()
refusals={}
for name,css,body,ahem,nonfixed in negative:
    result=native(a.candidate,raw(css,body,ahem),ahem,nonfixed)
    assert result.returncode!=0 and not result.stdout,(name,result.stderr)
    refusals[name]=result.stderr.decode().splitlines()[0]
a.out.write_text(json.dumps(dict(rows=rows,refusals=refusals,candidate_sha=sha(a.candidate.read_bytes()),chromium_sha=sha(a.chromium.read_bytes()),baseline_sha=sha(a.baseline.read_bytes())),indent=2,sort_keys=True)+"\n")
