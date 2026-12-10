#!/usr/bin/env python3
"""Certify production CLI use of genuine host-predecoded face in a bounded authored page."""
import argparse,hashlib,importlib.util,json,os,re,subprocess,tempfile
from pathlib import Path
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(description=__doc__)
for n in ('renderer','assets','font-list','sfnt-list','chromium','pair'):
    p.add_argument('--'+n,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.pair);pair=importlib.util.module_from_spec(spec);spec.loader.exec_module(pair)
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
fonts=json.loads(a.font_list.read_bytes())
sfnt=json.loads(a.sfnt_list.read_bytes())['results']
names=[('MozillaText-Regular.',400),('MozillaText-SemiBold.',600),('MozillaText-Bold.',700)]
origin='https://www.mozilla.org'; doc='/authored.html'; cssp='/fixture.css'
faces=[]
for name,weight in names:
    f,=[r for r in fonts if r['name'].removeprefix('font-').startswith(name)]
    d,=[r for r in sfnt if r['url']==f['url']]
    route=urlsplit(f['url']).path
    rf=a.assets/f['name']; sf=a.assets/'sfnt'/d['sfnt_name']
    assert pair.sha(rf.read_bytes())==f['sha256'] and pair.sha(sf.read_bytes())==d['sfnt_sha256']
    rule=f'@font-face{{font-display:swap;font-family:Mozilla Text;font-style:normal;font-weight:{weight};src:url("{route}") format("woff2")}}'
    flags=['--capture-font-face','Mozilla Text',str(weight),route,f['sha256'],d['sfnt_sha256'],str(rf.resolve()),str(sf.resolve())]
    faces.append((route,rule,flags,rf.read_bytes()))
html=b'<!doctype html><meta charset=utf-8><link rel=stylesheet href="/fixture.css"><p id=r>H</p><p id=m>H</p><p id=b>H</p>'
css=(''.join(face[1] for face in faces)+'body{margin:0;font-family:Mozilla Text;font-size:32px;line-height:40px}'
     'p{margin:0;}#m{font-weight:500;}#b{font-weight:700;}').encode()
pair.DOC=doc
pair.VIEW=(320,140)
pair.ASSETS={doc:('authored.html','text/html',pair.sha(html)),cssp:('fixture.css','text/css',pair.sha(css))}
def run(body_html=html, body_css=css, flags=None):
    core=['--capture-origin',origin,'--document-path',doc,'--capture-sheet',cssp,
          '--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','320','140']
    if flags is None:flags=[arg for f in faces for arg in f[2]]
    with pair.loopback({doc:body_html,cssp:body_css}) as (port,seen), tempfile.TemporaryDirectory(prefix='capture-font-') as home:
        result=subprocess.run([str(a.renderer.resolve()),str(port),*core,*flags],capture_output=True,timeout=15,env={'HOME':home,'PATH':'/usr/bin:/bin','LC_ALL':'C.UTF-8'})
        if result.returncode:
            assert result.stdout==b''
            return dict(code=result.returncode,requests=list(seen),reason=result.stderr.decode().strip().splitlines()[-1])
        native=json.loads(result.stdout)
        svg=native['svg']
        glyphs=[dict(face=int(f),scalar=int(c),x=float(x),y=float(y)) for f,c,x,y in re.findall(
            r'<use data-kind="trusted-glyph" href="#nt(\d+)-(\d+)" transform="translate\(([-.\d]+) ([-.\d]+)\)',svg)]
        return dict(code=0,requests=list(seen),sha256=pair.sha(result.stdout),svg_sha256=pair.sha(svg.encode()),typography=native.get('typography'),glyphs=glyphs)
native=run()
assert native['code']==0,native
assert native['requests']==[doc,cssp] and native['typography']=='trusted-capture-ascii-single-scalar-unhinted/1'
assert [(x['face'],x['scalar']) for x in native['glyphs']]==[(6,72),(6,72),(8,72)],native
controls={
    'no_host_opt_in': run(flags=[]),
    'unsupported_shaping': run(html.replace(b'>H</p>',b'>AV</p>',1)),
    'unapproved_author_descriptor':run(body_css=css.replace(b'font-style:normal',b'font-style:italic',1)),
    'malformed_pin':run(flags=[arg if i!=4 else '0'*64 for i,arg in enumerate(faces[0][2])]+faces[1][2]+faces[2][2]),
    'missing_author_rule':run(body_css=css.replace(faces[0][1].encode(),b'')),
}
assert controls['no_host_opt_in']['reason']=='zig-styled-browser: UnsupportedAtRule'
assert controls['unapproved_author_descriptor']['reason']=='zig-styled-browser: UnsupportedAtRule'
assert controls['unsupported_shaping']['reason']=='zig-styled-browser: UnsupportedFontFamilyMetrics'
assert controls['malformed_pin']['reason']=='zig-styled-browser: ResourceIdentityMismatch' and not controls['malformed_pin']['requests']
assert controls['missing_author_rule']['code']==0
assert [x['face'] for x in controls['missing_author_rule']['glyphs']]==[7,7,8]
local_rule=b'@font-face{ascent-override:84%;descent-override:36%;font-family:headline-fallback;line-gap-override:0%;size-adjust:98%;src:local("Helvetica Neue")}'
faceflags=[arg for f in faces for arg in f[2]]
absence=['--capture-unavailable-local-font','Helvetica Neue','622a3a201e5fb9d3e2863e9968bcda82c4665315b68650358e3925c9ef0bc117']
fallback_css=local_rule+css.replace(b'family:Mozilla Text;font-size:',b'family:headline-fallback,Mozilla Text;font-size:')
with_absence=run(body_css=fallback_css,flags=faceflags+absence)
assert with_absence['code']==0 and with_absence['glyphs']==native['glyphs'],with_absence
without_absence=run(body_css=fallback_css,flags=faceflags)
assert without_absence['reason']=='zig-styled-browser: UnsupportedAtRule',without_absence
tampered=run(body_css=fallback_css.replace(b'84%',b'83%'),flags=faceflags+absence)
assert tampered['reason']=='zig-styled-browser: UnsupportedAtRule',tampered
different_local=run(body_css=fallback_css.replace(b'Helvetica Neue',b'Noto Sans'),flags=faceflags+absence)
assert different_local['reason']=='zig-styled-browser: UnsupportedAtRule',different_local
wrong_attestation=run(body_css=fallback_css,flags=faceflags+absence[:-1]+['0'*64])
assert wrong_attestation['reason']=='zig-styled-browser: UnprovedCaptureLocalFontAvailability' and not wrong_attestation['requests'],wrong_attestation
italic=run(body_css=css+b'p{font-style:italic}')
assert italic['code']!=0,italic
controls.update(locally_unavailable_fallback=with_absence,missing_local_attestation=without_absence,
                altered_local_metrics=tampered,unknown_local=different_local,wrong_attestation=wrong_attestation,
                italic_paint_not_claimed=italic)
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,args=['--disable-background-networking'])
    ctx=b.new_context(offline=True,java_script_enabled=False,service_workers='block',viewport={'width':320,'height':140})
    routes={origin+doc:('text/html',html),origin+cssp:('text/css',css)}
    for route,_,_,raw in faces: routes[origin+route]=('font/woff2',raw)
    requests=[]
    def route(handler):
        url=handler.request.url
        if url in routes and handler.request.method=='GET':
            requests.append(url);kind,body=routes[url];handler.fulfill(status=200,body=body,headers={'Content-Type':kind,'Content-Security-Policy':"default-src 'none'; font-src 'self'; style-src 'self'; script-src 'none'"})
        else: handler.abort()
    ctx.route('**/*',route)
    page=ctx.new_page()
    assert page.goto(origin+doc).ok
    page.evaluate("() => document.fonts.ready.then(() => true)")
    cdp=ctx.new_cdp_session(page); cdp.send('DOM.enable'); cdp.send('CSS.enable')
    root=cdp.send('DOM.getDocument')['root']['nodeId']
    chromium=[]
    for selector in ('#r','#m','#b'):
        ident=cdp.send('DOM.querySelector',{'nodeId':root,'selector':selector})['nodeId']
        glyph=cdp.send('CSS.getPlatformFontsForNode',{'nodeId':ident})['fonts']
        bounds=page.evaluate('''s => { const e=document.querySelector(s),r=document.createRange(); r.selectNodeContents(e);
                               const p=r.getBoundingClientRect();return [p.x,p.y,p.width,p.height]; }''',selector)
        chromium.append(dict(selector=selector,glyph=glyph,bounds=bounds))
    assert [row['glyph'][0]['postScriptName'] for row in chromium]==['MozillaText-Regular','MozillaText-Regular','MozillaText-Bold']
    assert native['glyphs'][1]['y']-native['glyphs'][0]['y']==native['glyphs'][2]['y']-native['glyphs'][1]['y']==40
    assert chromium[1]['bounds'][1]-chromium[0]['bounds'][1]==chromium[2]['bounds'][1]-chromium[1]['bounds'][1]==40
    b.close()
print(json.dumps(dict(schema=1,scope='Production loopback native CLI and pinned offline Chromium, authored one-scalar runs using genuine public font responses; not whole-page, shaping, raster equality or standards score.',
                      renderer_sha256=pair.sha(a.renderer.read_bytes()),native=native,chromium=chromium,
                      chromium_requested=sorted(requests),controls=controls),indent=2))
