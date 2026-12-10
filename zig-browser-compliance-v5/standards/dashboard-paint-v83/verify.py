#!/usr/bin/env python3
"""Authored production-CLI checks, exact archive replays are separate."""
import argparse,hashlib,json,subprocess,tempfile
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser()
for k in ("candidate","baseline","chromium","ahem_css","ahem_font","regular_font","out"):
    p.add_argument("--"+k.replace("_","-"),type=Path,required=True)
a=p.parse_args()
fixed=["--certify-static","--fixed-first-frame","--standards-body-flow","--viewport","160","100"]
port_size=(160,100)
CSS=a.ahem_css.read_bytes()
TTF=a.ahem_font.read_bytes()
common="body{margin:0;background:white}"
ordinary="main{width:60px;height:30px;background:#dca632;border:3px solid #1b3a57}"
table_css=common + "table{border-collapse:collapse;font:10px/14px Ahem}thead{vertical-align:bottom}td{padding:2px;background:#dca632}.deep{padding-top:16px}"
cases=[
 ("opaque-inset",common+ordinary+"main{box-shadow:inset 0 0 0 9999px red}","<main></main>",False),
 ("variable-translucent-inset",common+ordinary+"body{--accent:transparent;--type:rgba(0,0,0,.05)}main{box-shadow:inset 0 0 0 9999px var(--state,var(--type,var(--accent)))}","<main></main>",False),
 ("transparent-inset",common+ordinary+"main{box-shadow:inset 0 0 0 2px transparent}","<main></main>",False),
 ("deferred-padding-fallback",common+"main{--v:6px;--h:12px;width:60px;height:30px;background:red;padding:var(--v) var(--missing,var(--h));padding-right:7px!important}","<main></main>",False),
 ("initial-user-selection-no-effect",common+ordinary+"main{user-select:none;-webkit-user-select:none;-moz-user-select:none}","<main></main>",False),
 ("zero-area-inset",common+"main{width:60px;height:0;box-shadow:inset 0 0 0 9px red}","<main></main>",False),
 ("one-axis-full-coverage",common+ordinary+"main{box-shadow:inset 0 0 0 15px #12abef}","<main></main>",False),
 ("aligned-cell-paint",table_css+"td{box-shadow:inset 0 0 0 9999px rgba(0,0,0,.05)}","<table><thead><tr><td>A</td><td class=deep>B</td></tr></thead></table>",True),
 ("aligned-cell-border-paint",table_css+"td{box-shadow:inset 0 0 0 9999px red;border-bottom:2px solid blue}","<table><thead><tr><td>A</td><td class=deep>B</td></tr></thead></table>",True),
 ("unsup-touch-no-effect",common+ordinary+"main{-webkit-overflow-scrolling:touch}","<main></main>",False),
 ("initial-transition-no-effect",common+ordinary+"main{-moz-appearance:none;transition:border-color .15s ease-in-out,box-shadow .15s ease-in-out}","<main></main>",False),
 ("hidden-placeholder-live-proof",common+ordinary+".gone{display:none}.control::placeholder{color:red;opacity:1}","<section class=gone><input class=control placeholder='Shown only without CSS'></section><main></main>",False),
 ("temporal-host-proved-absent",common+ordinary+".gone{display:none}.control::-webkit-date-and-time-value{min-width:85px;height:1.5em;margin:0}.control::-webkit-datetime-edit{display:block;padding:0}","<section class=gone><input class=control type=text></section><main></main>",False),
 ("file-host-proved-absent",common+ordinary+".gone{display:none}.control:hover:not(:disabled):not([readonly])::file-selector-button{background:lime}.control::-webkit-file-upload-button{background:red}","<section class=gone><input class=control type=text></section><main></main>",False),
 ("stock-invalid-gecko-list",common+ordinary+"main,input::-moz-color-swatch{background:red}","<main></main>",False),
 ("color-host-proved-absent",common+ordinary+".gone{display:none}.control::-webkit-color-swatch{background:red}","<section class=gone><input class=control type=text></section><main></main>",False),
 ("range-host-proved-absent",common+ordinary+".gone{display:none}.control:focus::-webkit-slider-thumb{background:red}.control::-webkit-slider-thumb:active{background:red}","<section class=gone><input class=control type=text></section><main></main>",False),
]
negatives=[
 ("partial",common+ordinary+"main{box-shadow:inset 0 0 0 3px red}","<main></main>",False),
 ("supplied-blur",common+ordinary+"main{box-shadow:inset 0 0 3px 9999px red}","<main></main>",False),
 ("outside",common+ordinary+"main{box-shadow:0 0 0 9999px red}","<main></main>",False),
 ("multiple",common+ordinary+"main{box-shadow:inset 0 0 0 9999px red,inset 0 0 0 9999px blue}","<main></main>",False),
 ("non-fixed-shadow",common+ordinary+"main{box-shadow:inset 0 0 0 9999px red}","<main></main>",False),
 ("unmodeled-starting-style",common+ordinary+"main{transition:opacity .15s ease-in-out}@starting-style{main{opacity:0}}","<main></main>",False),
 ("hidden-placeholder-cascade-reversal",common+ordinary+".gone{display:none}#show{display:block}.control::placeholder{color:red;opacity:1}","<section class=gone id=show><input class=control placeholder=Visible></section><main></main>",False),
 ("visible-placeholder",common+ordinary+".control::placeholder{color:red;opacity:1}","<input class=control placeholder=Visible><main></main>",False),
 ("fractional-table-ink",table_css.replace("10px/14px","12px/14px")+"td{box-shadow:inset 0 0 0 9999px rgba(0,0,0,.05)}","<table><thead><tr><td>A</td><td class=deep>B</td></tr></thead></table>",True),
 ("translucent-shadow-backdrop",common+"main{width:60px;height:30px;box-shadow:inset 0 0 0 9999px rgba(0,0,0,.05)}","<main></main>",False),
 ("possible-temporal-host",common+ordinary+".gone{display:none}.control::-webkit-datetime-edit{background:red}","<section class=gone><input class=control type=date></section><main></main>",False),
 ("possible-file-host",common+ordinary+".gone{display:none}.control::file-selector-button{background:red}","<section class=gone><input class=control type=file></section><main></main>",False),
 ("possible-color-host",common+ordinary+".gone{display:none}.control::-webkit-color-swatch{background:red}","<section class=gone><input class=control type=color></section><main></main>",False),
 ("possible-range-host",common+ordinary+".gone{display:none}.control:focus::-webkit-slider-thumb{background:red}","<section class=gone><input class=control type=range></section><main></main>",False),
 ("encoded-range-host",common+ordinary+".gone{display:none}.control::-webkit-slider-thumb:active{background:red}","<section class=gone><input class=control type='r&#97;nge'></section><main></main>",False),
]
def html(css,body,font):
    link='<link rel="stylesheet" href="/fonts/ahem.css">' if font else ""
    return ("<!doctype html><html><head>"+link+"<style>"+css+"</style></head><body>"+body+"</body></html>").encode()

def zig(binary,raw,font,omit_fixed=False):
    flags=fixed.copy()
    if omit_fixed: flags.remove("--fixed-first-frame")
    if not font: return subprocess.run([binary,"snapshot",*flags],input=raw,capture_output=True,timeout=10)
    flags.remove("--fixed-first-frame")
    return subprocess.run([binary,"snapshot",*flags,"--font-regular",a.regular_font,"--wpt-ahem-css",a.ahem_css,
                           "--wpt-ahem-font",a.ahem_font],input=raw,capture_output=True,timeout=10)

def sha(v): return hashlib.sha256(v).hexdigest()

def chrom(context,raw,font,root):
    page=context.new_page()
    def serve(route):
        pair={"https://fixture.invalid/":(raw,"text/html"),"https://fixture.invalid/fonts/ahem.css":(CSS,"text/css"),
              "https://fixture.invalid/fonts/Ahem.ttf":(TTF,"font/ttf")}.get(route.request.url)
        if pair is None: route.abort()
        else: route.fulfill(status=200,content_type=pair[1],body=pair[0])
    page.route("**/*",serve)
    assert page.goto("https://fixture.invalid/").ok
    if font: assert page.evaluate("document.fonts.ready.then(()=>document.fonts.check('10px Ahem'))")
    chrom_acts=page.evaluate("""() => [...document.querySelectorAll('main,td,input')].map(e=>{
      const r=e.getBoundingClientRect(); const s=getComputedStyle(e);
      const actual=document.createRange();actual.selectNodeContents(e);const t=actual.getBoundingClientRect();
      return {tag:e.localName,rect:[r.x,r.y,r.width,r.height],content:[t.x,t.y,t.width,t.height],clip:s.backgroundClip,
      vertical:s.verticalAlign,shadow:s.boxShadow,cursor:s.cursor,visible:e.getClientRects().length};
    })""")
    path=root/"chromium.png"
    page.screenshot(path=path)
    page.close()
    return Image.open(path).convert("RGB").tobytes(),chrom_acts

rows=[]
with tempfile.TemporaryDirectory() as work, sync_playwright() as w:
    work=Path(work)
    browser=w.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True)
    context=browser.new_context(offline=True,java_script_enabled=False,service_workers="block",viewport={"width":160,"height":100})
    p=context.new_page()
    not_supported=p.evaluate("()=>[CSS.supports('-webkit-overflow-scrolling','touch'),CSS.supports('-moz-appearance','none'),CSS.supports('-webkit-appearance','none')]")
    p.close()
    assert not_supported==[False,False,True]
    for name,css,body,font in cases:
        raw=html(css,body,font)
        prior=zig(a.baseline,raw,font)
        result=zig(a.candidate,raw,font)
        assert prior.returncode!=0 and not prior.stdout,(name,prior.stderr)
        assert result.returncode==0,(name,result.stderr)
        reference,obs=chrom(context,raw,font,work)
        frame=json.loads(result.stdout)
        svg=work/"native.svg"
        png=work/"native.png"
        svg.write_text(frame["svg"])
        subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page","--export-width=160","--export-height=100",f"--export-filename={png}"],check=True,capture_output=True,timeout=15)
        native=Image.open(png).convert("RGB").tobytes()
        if native!=reference:
            diff=[(i//3%160,i//3//160,reference[(i//3)*3:(i//3)*3+3].hex(),native[(i//3)*3:(i//3)*3+3].hex()) for i,(b,c) in enumerate(zip(reference,native)) if b!=c]
            raise AssertionError((name,obs,len(diff),diff[:12]))
        rows.append(dict(name=name,source_sha256=sha(raw),rgb_sha256=sha(native),chromium_observations=obs,certificate=frame["certificate"]))
    browser.close()
refused={}
for name,css,body,font in negatives:
    result=zig(a.candidate,html(css,body,font),font,name=="non-fixed-shadow")
    assert result.returncode!=0 and not result.stdout,(name,result.stderr)
    refused[name]=result.stderr.decode().splitlines()[0]
a.out.write_text(json.dumps(dict(rows=rows,refs=refused,chromium_sha256=sha(a.chromium.read_bytes()),candidate_sha256=sha(a.candidate.read_bytes()),baseline_sha256=sha(a.baseline.read_bytes()),chromium_css_supports=not_supported),sort_keys=True,indent=2)+"\n")
