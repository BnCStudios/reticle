#!/usr/bin/env python3
"""Pinned Chromium differential of clipped ink, viewport fixed, and inset bands."""
import argparse, hashlib, io, json, subprocess
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright
PIN='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
VIEW=(180,120)
URL='https://fixture.invalid/native'
def h(b): return hashlib.sha256(b).hexdigest()
def rgb(b): return Image.open(io.BytesIO(b)).convert('RGB').tobytes()
def source(css, body):
    return '<!doctype html><html><head><style>body{margin:0}'+css+'</style></head><body>'+body+'</body></html>'
UTILITY='.visual,.focusable:not(:focus):not(:focus-within){width:1px!important;height:1px!important;padding:0!important;margin:-1px!important;overflow:hidden!important;clip:rect(0,0,0,0)!important;white-space:nowrap!important;border:0!important}.focusable:not(:focus):not(:focus-within):not(caption),.visual:not(caption){position:absolute!important}.visual *,.focusable:not(:focus):not(:focus-within) *{overflow:hidden!important}'
CLIP_SKIN='#concealed{background:red;color:red} #witness{display:block;width:30px;height:20px;background:blue} #concealed:not(:empty)+#witness{background:green}'
def clip_case(kind='visual', hidden='A label with no ink', special='', extra=''):
    return source(UTILITY+CLIP_SKIN+extra, '<span id=concealed class="'+kind+'" '+special+'>'+hidden+'</span><div id=witness></div>')
def fixed_case(style, sticky=False):
    return source('#normal{height:390px;background:#ddd}#fixed{position:fixed;background:#086;z-index:2;'+style+'}'
                  +('#sticky{position:sticky;top:0;background:#823;width:100px;height:25px}' if sticky else ''),
                  '<div id=fixed></div>'+('<div id=sticky></div>' if sticky else '')+'<div id=normal></div>')
def shadows(style, backdrop='#e0e3e9', frame=''):
    return source('section{width:100px;height:55px;background:'+backdrop+';box-shadow:'+style+';'+frame+'}', '<section id=shadow></section>')
def run(a):
    assert h(a.chromium.read_bytes())==PIN
    clip_cases=[
        ('clipped-label-retains-selector',clip_case()),
        ('focusable-variant-unfocused',clip_case('focusable')),
        ('clipped-empty-selects-different-sibling',clip_case(hidden='')),
        ('non-positioned-clip-is-ignored',source('#concealed{display:block;width:30px;height:20px;background:red;clip:rect(0,0,0,0)}','<span id=concealed></span>')),
        ('explicit-action-label',source(UTILITY+'button{display:block;width:60px;height:80px;background:green;padding:0;border:0;margin:0}', '<button type=button aria-label="  Open   panel  "><span id=concealed class=visual>Semantics</span></button>')),
    ]
    fixed_cases=[
      ('fixed-left-top',fixed_case('left:7px;top:10px;width:50px;height:20px'),(0,31,180,270)),
      ('fixed-right-bottom',fixed_case('right:7px;bottom:10px;width:50px;height:20px'),(0,31,180,270)),
      ('fixed-inset-percent',fixed_case('left:10%;right:15%;top:10%;bottom:20%'),(0,31,180,270)),
      ('fixed-and-sticky',fixed_case('right:0;top:0;width:130px;height:14px',True),(0,31,180,270)),
      ('fixed-percentage-size',fixed_case('left:8px;top:10px;width:30%;height:30%'),(0,31,180,270)),
    ]
    shadow_cases=[
      ('single-right-band', shadows('inset -1px 0 0 rgba(0,0,0,.25)')),
      ('opposite-left-band', shadows('inset +4px 0 0 #a20010')),
      ('crossed-top-left', shadows('inset 4px 9px #37007b')),
      ('crossed-bottom-right', shadows('inset -6px -2px 0 3px #647120')),
      ('four-bands-opaque', shadows('inset 0 0 0 3px #789a16')),
      ('offset-cover', shadows('inset 140px 0 0 0 rgba(0,0,0,.25)')),
      ('wide-spread-legacy', shadows('inset 0 0 0 80px rgba(0,0,0,.25)')),
      ('padded-box', shadows('inset -3px -2px 0 0 #200329',frame='padding:5px 7px;border:4px solid #303030')),
      ('box-shadow-winner', shadows('inset -3px 0 0 red;box-shadow:none')),
    ]
    argv=[str(a.renderer),'snapshot','--certify-static','--standards-body-flow','--viewport',*map(str,VIEW)]
    attempts=[(name,body,None) for name,body in clip_cases+shadow_cases]+[(name,body,scroll) for name,body,ys in fixed_cases for scroll in ys]
    rows=[]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
            args=['--hide-scrollbars','--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
        c=browser.new_context(viewport=dict(zip(('width','height'),VIEW)),device_scale_factor=1,
                              service_workers='block',java_script_enabled=False,offline=True)
        page=c.new_page(); svg=c.new_page()
        def route(r):
            return r.fulfill(status=200,content_type='text/html; charset=utf-8',body=body) if r.request.url==URL else r.abort()
        c.route('**/*',route)
        for name,body,scroll in attempts:
            page.goto(URL,wait_until='load')
            meta=page.evaluate("""y=>{
                if(y!==null)window.scrollTo(0,y);
                const o={scroll:window.scrollY};
                for(const id of ['fixed','sticky','concealed','witness','shadow']){
                    const e=document.getElementById(id); if(!e)continue;
                    const q=e.getBoundingClientRect(),s=getComputedStyle(e);
                    o[id]={rect:[q.x,q.y,q.width,q.height],clip:s.clip,css_position:s.position,
                           text:e.textContent,hitAtOwnStart: e===document.elementFromPoint(Math.max(0,q.x),Math.max(0,q.y))};
                } return o;
            }""",scroll)
            if scroll is not None: assert meta['scroll']==scroll
            options=['--fixed-first-frame'] if scroll is None else ['--sticky-scroll-snapshot','--scroll',str(scroll)]
            got=subprocess.run([*argv,*options],input=body.encode(),capture_output=True,timeout=20)
            row={'name':name,'scroll':scroll,'source_sha256':h(body.encode()),'chromium':meta,'native_bytes':len(got.stdout)}
            if got.returncode:
                assert not got.stdout
                row.update(same=False,reason=got.stderr.decode().strip())
            else:
                native=json.loads(got.stdout)
                if name=='explicit-action-label':
                    assert 'button "Open panel"' in page.locator('button').aria_snapshot()
                    assert [x['name'] for x in native['actions']]==['Open panel']
                else:
                    assert not native['actions']
                svg.set_content('<style>body{margin:0}</style>'+native['svg'])
                want=rgb(page.screenshot()); actual=rgb(svg.screenshot())
                row.update(same=want==actual,chromium_rgb=h(want),native_rgb=h(actual),frame_hash=h(got.stdout))
                if want!=actual:
                    Image.frombytes('RGB',VIEW,want).save(a.output.parent/f'{name}-{scroll}-chromium.png')
                    Image.frombytes('RGB',VIEW,actual).save(a.output.parent/f'{name}-{scroll}-zig.png')
            rows.append(row)
        c.close(); browser.close()
    refusals=[]
    negative=[
      ('interactive-clipped-leaf',clip_case(special='tabindex=0'),['--fixed-first-frame']),
      ('clipped-nested-control',clip_case(hidden='<button>X</button>'),['--fixed-first-frame']),
      ('clip-without-focus-proof',clip_case('focusable'),[]),
      ('box-shadow-blur',shadows('inset -1px 0 2px red'),['--fixed-first-frame']),
      ('box-shadow-translucent-parent-backdrop',shadows('inset -1px 0 0 rgba(0,0,0,.25)','rgba(40,20,0,.25)'),['--fixed-first-frame']),
      ('fixed-auto-static-placement',fixed_case('top:10px;width:20px;height:20px'),['--sticky-scroll-snapshot','--scroll','2']),
      ('fixed-root-overflow-unproved',fixed_case('left:10px;top:10px;width:20px;height:20px').replace('body{margin:0}','html{overflow:hidden}body{margin:0}'),['--sticky-scroll-snapshot','--scroll','2']),
    ]
    for name,body,opts in negative:
        got=subprocess.run([*argv,*opts],input=body.encode(),capture_output=True,timeout=20)
        assert got.returncode and not got.stdout,(name,got.returncode)
        refusals.append({'name':name,'source_sha256':h(body.encode()),'reason':got.stderr.decode().splitlines()[-1]})
    out={'scope':'Authored script-free compatibility proof; no WPT score. Clipped action labels only where exact authored aria-label is proved.',
         'chromium':PIN,'binary':h(a.renderer.read_bytes()),'rows':rows,'atomic_refusals':refusals}
    a.output.write_text(json.dumps(out,indent=2,sort_keys=True)+'\n')
    failures=[(r['name'],r['scroll'],r.get('reason')) for r in rows if not r['same']]
    print(json.dumps({'total':len(rows),'exact':len(rows)-len(failures),'failures':failures,'refusals':len(refusals)}))
    assert not failures
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    for key in ('renderer','chromium','output'): p.add_argument('--'+key,type=lambda x:Path(x).resolve(),required=True)
    run(p.parse_args())
