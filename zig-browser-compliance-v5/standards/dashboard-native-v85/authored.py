#!/usr/bin/env python3
"""Authored v85 production renderer comparisons, local stock Chromium only."""
import argparse, base64, hashlib, io, json, pathlib, subprocess, tempfile
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright
from xml.etree import ElementTree as ET

W,H=160,80
PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FONT_PIN="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
def sha(b):return hashlib.sha256(b).hexdigest()
def html(css,body):
    return f'<!doctype html><html><head><style>body{{margin:0;background:white}}{css}</style></head><body>{body}</body></html>'
G='.group>.toggle:checked+.tile,.group>.toggle:focus+.tile,.group>.tile.active,.group>.tile:active,.group>.tile:focus,.group>.tile:hover'
P='#probe{width:60px;height:25px;margin:0;background:lime}'
T='<div id="probe" class="tile"></div>'
GROUP='<section class="group">'+T+'</section>'
U='body{font-family:"Noto Sans"}p{margin:0;font-size:24px;line-height:1.2;color:red;'
WORDS='<p id="probe">ONE MORE</p>'
good={
 'group-initial-states-portable':(P+G+'{filter:blur(2px)}',GROUP,{}),
 'group-unrelated-authored-active':(P+G+'{filter:blur(2px)}','<div class="active"></div>'+GROUP,{}),
 'group-active-grandchild-not-child':(P+G+'{filter:blur(2px)}','<section class="group"><div><div id="probe" class="tile active"></div></div></section>',{}),
 'group-checked-intervening-element':(P+'input{display:none}'+G+'{filter:blur(2px)}','<section class="group"><input class="toggle" type="checkbox" checked><div></div>'+T+'</section>',{}),
 'group-unchecked-adjacent':(P+'input{display:none}'+G+'{filter:blur(2px)}','<section class="group"><input class="toggle" type="checkbox"> '+T+'</section>',{}),
 'actual-authored-active-kept':(P+'.group>.tile.active{background:blue}','<section class="group"><div id="probe" class="tile active"></div></section>',{}),
 'background-clears-prior-red':(P+'#probe{background-color:red;background:0 0}',T,{'backgroundColor':'rgba(0, 0, 0, 0)'}),
 'background-clears-via-priority':(P+'#probe{background-color:red!important;background:0 0!important;color:blue}',T,{'backgroundColor':'rgba(0, 0, 0, 0)'}),
 'background-keeps-important':(P+'#probe{background-color:red!important;background:0 0}',T,{'backgroundColor':'rgb(255, 0, 0)'}),
 'background-later-color':(P+'#probe{background:0 0;background-color:blue}',T,{'backgroundColor':'rgb(0, 0, 255)'}),
 'filter-explicit-none':(P+'#probe{filter:none}',T,{'filter':'none'}),
 'filter-initial-via-missing-variable':(P+'#probe{filter:var(--none)}',T,{'filter':'none'}),
 'filter-explicit-unset':(P+'#probe{filter:unset}',T,{'filter':'none'}),
 'filter-substitution-with-none':(P+'#probe{--identity:none;filter:var(--identity)}',T,{'filter':'none'}),
}
tint={
 'underline-separate-ink':('text-decoration:underline;text-decoration-color:blue','rgb(0, 0, 255)','#0000ff',None),
 'underline-separate-alpha':('text-decoration:underline;text-decoration-color:rgba(0,0,255,.5)','rgba(0, 0, 255, 0.5)','#0000ff',.5019608),
 'underline-shorthand-resets-ink':('text-decoration-color:blue;text-decoration:underline','rgb(255, 0, 0)','#ff0000',None),
 'underline-important-over-reset':('text-decoration-color:blue!important;text-decoration:underline','rgb(0, 0, 255)','#0000ff',None),
 'underline-prefixed-ignored-standard-variable':('text-decoration:underline;--ink:0,128,0;text-decoration-color:RGBA(var(--ink),1);-webkit-text-decoration-color:blue!important','rgb(0, 128, 0)','#008000',None),
 'underline-standard-next-to-invalid-prefix':('text-decoration:underline;-webkit-text-decoration-color:blue;text-decoration-color:lime','rgb(0, 255, 0)','#00ff00',None),
 'underline-missing-variable-current':('text-decoration:underline;text-decoration-color:blue;text-decoration-color:var(--missing)','rgb(255, 0, 0)','#ff0000',None),
 'underline-unsupported-prefix-only':('text-decoration:underline;-webkit-text-decoration-color:blue!important','rgb(255, 0, 0)','#ff0000',None),
 'underline-transparent':('text-decoration:underline;text-decoration-color:transparent','rgba(0, 0, 0, 0)',None,None),
}
bad={
 'group-active-must-not-hide-live-effect':(P+G+'{filter:blur(2px)}','<section class="group"><div id="probe" class="tile active"></div></section>',True,'UncertifiedStylesheet'),
 'group-checked-must-not-hide-live-effect':(P+'input{display:none}'+G+'{filter:blur(2px)}','<section class="group"><input class="toggle" type="checkbox" checked> '+T+'</section>',True,'UncertifiedStylesheet'),
 'group-radio-unproved':(P+'input{display:none}'+G+'{filter:blur(2px)}','<section class="group"><input class="toggle" type="radio" checked> '+T+'</section>',True,'UncertifiedStylesheet'),
 'group-no-fresh-guard':(P+G+'{filter:blur(2px)}',GROUP,False,'UncertifiedStylesheet'),
 'group-autofocus-unproved':(P+G+'{filter:blur(2px)}',GROUP+'<input autofocus>',True,'UncertifiedStylesheet'),
 'group-negated-state-live':(P+'.group>.tile:not(:active){filter:blur(2px)}',GROUP,True,'UncertifiedStylesheet'),
 'background-invalid-overlong':(P+'#probe{background:0 0 0}',T,True,'UncertifiedStylesheet'),
 'background-layer-image-unproved':(P+'#probe{background:0 0 linear-gradient(red,blue)}',T,True,'UncertifiedStylesheet'),
 'filter-identity-function-not-none':(P+'#probe{filter:brightness(1)}',T,True,'UncertifiedStylesheet'),
 'filter-variable-active-function':(P+'#probe{--not-none:invert(1);filter:var(--not-none)}',T,True,'UncertifiedComputedValue'),
 'underline-complex-mixed-layer-unproved':(U+'text-decoration:underline;text-decoration-color:var(--ink);--ink:color-mix(in srgb,red,blue)}',WORDS,True,'UncertifiedComputedValue'),
 'underline-descender-ink-unproved':(U+'text-decoration:underline;text-decoration-color:blue}',WORDS.replace('ONE MORE','Reply today'),True,'UnsupportedTextDecorationInkSkip'),
}
p=argparse.ArgumentParser()
for a in ('renderer','chrome','font','output'):p.add_argument('--'+a,type=pathlib.Path,required=True)
a=p.parse_args()
assert sha(a.chrome.read_bytes())==PIN and sha(a.font.read_bytes())==FONT_PIN
font64=base64.b64encode(a.font.read_bytes()).decode()
report={'chromium_sha256':PIN,'font_sha256':FONT_PIN,'renderer_sha256':sha(a.renderer.read_bytes()),'controls':{}}
def stock(page,raw,font=False):
    page.set_content(raw,wait_until='load')
    if font:
        page.evaluate('''async b=>{const f=new FontFace("Noto Sans","url(data:font/ttf;base64,"+b+")");document.fonts.add(await f.load());await document.fonts.ready}''',font64)
    state=page.locator('#probe').evaluate('e=>{const c=getComputedStyle(e);return {backgroundColor:c.backgroundColor,filter:c.filter,textDecorationColor:c.textDecorationColor,textDecorationLine:c.textDecorationLine,color:c.color}}')
    return state,Image.open(io.BytesIO(page.screenshot())).convert('RGB')
def native(raw,font=False,fixed=True):
    cmd=[str(a.renderer),'snapshot','--certify-static','--standards-body-flow','--viewport',str(W),str(H)]
    if fixed:cmd+=['--fixed-first-frame']
    if font:cmd+=['--font-regular',str(a.font)]
    r=subprocess.run(cmd,input=raw.encode(),capture_output=True,timeout=12)
    return r
def raster(svg):
    with tempfile.TemporaryDirectory() as tmp:
        src,out=pathlib.Path(tmp)/'frame.svg',pathlib.Path(tmp)/'frame.png'
        src.write_text(svg)
        subprocess.run(['/usr/bin/inkscape',str(src),'--export-area-page',f'--export-width={W}',f'--export-height={H}',f'--export-filename={out}'],check=True,capture_output=True,timeout=12)
        return Image.open(out).convert('RGB')
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chrome),chromium_sandbox=True,args=['--disable-background-networking'])
    ctx=browser.new_context(viewport={'width':W,'height':H},device_scale_factor=1,java_script_enabled=False,service_workers='block',offline=True)
    page=ctx.new_page()
    for name,(css,body,expected) in good.items():
        raw=html(css,body)
        state,chrome=stock(page,raw)
        r=native(raw)
        row={'native_exit':r.returncode,'stderr':r.stderr.decode(),'chromium':state,'raw_sha256':sha(raw.encode())}
        if not r.returncode:
            im=raster(json.loads(r.stdout)['svg'])
            row['rgb_diff']=sum(any(px) for px in ImageChops.difference(im,chrome).getdata())
            row['rgb_match']=row['rgb_diff']==0
        row['pass']=row.get('rgb_match',False) and all(state[k]==v for k,v in expected.items())
        report['controls'][name]=row
    for name,(css,expected,ink,opacity) in tint.items():
        raw=html(U+css+'}',WORDS)
        state,chrome=stock(page,raw,True)
        r=native(raw,True)
        row={'native_exit':r.returncode,'stderr':r.stderr.decode(),'chromium':state,'raw_sha256':sha(raw.encode())}
        if not r.returncode:
            svg=json.loads(r.stdout)['svg']
            im=raster(svg)
            elements=ET.fromstring(svg)
            outline=[x.attrib for x in elements.iter() if x.attrib.get('data-kind')=='trusted-underline']
            row['native_underlines']=outline
            row['rgb_diff']=sum(any(px) for px in ImageChops.difference(im,chrome).getdata())
            if outline:
                mark=outline[0]
                sample=(int(float(mark['width']))//2,int(mark['y']))
                row['stripe_rgb']={'zig':im.getpixel(sample),'chromium_at_same_coordinate':chrome.getpixel(sample)}
            same_pixel='stripe_rgb' in row and len(set(map(tuple,row['stripe_rgb'].values())))==1
            correct_shape=not outline if ink is None else (len(outline)==1 and outline[0]['fill']==ink and (outline[0].get('fill-opacity') is None if opacity is None else abs(float(outline[0]['fill-opacity'])-opacity)<1e-6) and same_pixel)
            row['pass']=state['textDecorationColor']==expected and state['textDecorationLine']=='underline' and correct_shape
        report['controls'][name]=row
    for name,(css,body,fixed,error) in bad.items():
        raw=html(css,body)
        r=native(raw,name.startswith('underline'),fixed)
        report['controls'][name]={'native_exit':r.returncode,'stdout_bytes':len(r.stdout),'stderr':r.stderr.decode(),'expected':error,'pass':r.returncode!=0 and not r.stdout and error.encode() in r.stderr,'raw_sha256':sha(raw.encode())}
    # Chromium's real row state depends on a real pointer gesture. CSS
    # declarations removed in a fresh capture are not valid after this.
    three=html(P+G+'{background:blue!important}','<section class="group"><button id="probe" class="tile"></button></section>')
    state,_=stock(page,three)
    initial=state['backgroundColor']
    page.mouse.move(12,12)
    hovered=page.locator('#probe').evaluate('e=>[e.matches(":hover"),getComputedStyle(e).backgroundColor]')
    page.mouse.down()
    pressed=page.locator('#probe').evaluate('e=>[e.matches(":active"),e.matches(":focus"),getComputedStyle(e).backgroundColor]')
    page.mouse.up();page.mouse.move(150,70)
    report['controls']['real-hover-and-held-press']={'initial':initial,'hovered':hovered,'pressed':pressed,'pass':initial=='rgb(0, 255, 0)' and hovered==[True,'rgb(0, 0, 255)'] and pressed==[True,True,'rgb(0, 0, 255)']}
    browser.close()
report['total']=len(report['controls']);report['passed']=sum(x.get('pass',False) for x in report['controls'].values())
a.output.write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps({'passed':report['passed'],'total':report['total'],'failed':[k for k,v in report['controls'].items() if not v.get('pass')]}))
if report['total']!=report['passed']: raise SystemExit(1)
