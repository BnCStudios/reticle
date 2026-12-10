#!/usr/bin/env python3
"""Exercise real native SVG path paint, including symbols at their normal-flow screen boxes."""
import argparse,hashlib,io,json,re,subprocess
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright
PIN='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
ARCHIVE='d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c'
URL='https://fixture.invalid/svg'
VIEW=(180,120)
def h(b): return hashlib.sha256(b).hexdigest()
def rgb(b): return Image.open(io.BytesIO(b)).convert('RGB').tobytes()
def doc(symbol, inner, css='', view='', attrs=''):
    definitions='<svg style="display:none">'+symbol+'</svg>' if symbol else ''
    return ('<!doctype html><html><head></head><body style="margin:0"><div style="height:7px;width:100px;background:#d5dae0"></div>'
            +definitions+f'<svg id=graphic style="display:block;width:50px;height:30px;margin:3px 0 5px 11px;color:#56a;{css}" {view} {attrs}>'+inner+
            '</svg><div style="height:15px;width:100px;background:#ecd"></div></body></html>')
def run(a):
    assert h(a.chromium.read_bytes())==PIN
    assert h(a.archive.read_bytes())==ARCHIVE
    symbol='<symbol id="mark" viewBox="-3 2 16 20"><path d="M-4 1H20V13H-4z"/><path fill="#b61" d="M1 9h9v9h-9z"/></symbol>'
    checks=[
      ('direct-path-currentColor', doc('', '<path d="M0 0H20V16H0z"/><path fill="#b71" d="M0 0l20 16h-20z"/>','fill:currentColor','viewBox="0 0 20 16"')),
      ('local-viewBox-use', doc(symbol, '<use href="#mark"/>','fill:currentColor')),
      ('href-precedes-xlink', doc(symbol, '<use href="#mark" xlink:href="#missing"/>','fill:#372')),
      ('xlink-local-fallback', doc(symbol, '<use xlink:href="#mark"/>','fill:#372')),
      ('presentation-currentColor', doc(symbol, '<use href="#mark"/>',attrs='fill="currentColor"')),
      ('inline-fill-wins-presentation', doc(symbol, '<use href="#mark"/>','fill:#e24',attrs='fill="currentColor"')),
      ('symbol-fill-overrides-use', doc(symbol.replace('viewBox=', 'fill="#906" viewBox='), '<use href="#mark" fill="#5c6"/>','fill:currentColor')),
      ('path-fill-overrides-currentColor', doc('', '<path fill="#d4a" d="M0 0h20v10h-20z"/>','fill:currentColor','viewBox="0 0 20 10"')),
      ('evenodd', doc('', '<path fill-rule="evenodd" d="M0 0H20V20H0zM4 4H16V16H4z"/>','fill:#3a6','viewBox="0 0 20 20"')),
      ('missing-local-id-reserves-space', doc(symbol, '<use href="#missing"/>','fill:currentColor')),
      ('empty-use-reserves-space', doc(symbol, '<use/>','fill:currentColor')),
      ('intrinsic-local-units', doc('', '<path fill="red" d="M5 4h10v7h-10z"/>')),
    ]
    archived=a.archive.read_text(encoding='utf-8')
    stock=list(re.finditer(r'<symbol id="([A-Za-z0-9_-]+)" viewBox="[^"]+">.*?</symbol>',archived))
    assert len(stock) >= 15
    for item in stock:
        checks.append(('archive-symbol-'+item[1],doc(item[0],f'<use href="#{item[1]}"/>','fill:currentColor')))
    argv=[str(a.renderer),'snapshot','--certify-static','--fixed-first-frame','--standards-body-flow','--viewport',*map(str,VIEW)]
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
        for name,body in checks:
            page.goto(URL,wait_until='load')
            geom=page.evaluate("""() => [...document.body.children].slice(-2).map(e=>{
                const r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height];})""")
            assert geom==[[11,10,50,30],[0,45,100,15]],(name,geom)
            want=rgb(page.screenshot())
            got=subprocess.run(argv,input=body.encode(),capture_output=True,timeout=20)
            if got.returncode:
                assert not got.stdout
                rows.append({'name':name,'same':False,'error':got.stderr.decode(),'source':h(body.encode())})
                continue
            native=json.loads(got.stdout)
            assert not native['actions'] and '<script' not in native['svg'] and 'href="#mark"' not in native['svg']
            svg.set_content('<style>body{margin:0}</style>'+native['svg'])
            actual=rgb(svg.screenshot())
            assert ('svg-path-viewport' in native['svg']) == (name not in {'missing-local-id-reserves-space','empty-use-reserves-space'})
            if want!=actual:
                Image.frombytes('RGB',VIEW,want).save(a.output.parent/(name+'-chromium.png'))
                Image.frombytes('RGB',VIEW,actual).save(a.output.parent/(name+'-native.png'))
            rows.append({'name':name,'same':want==actual,'source':h(body.encode()),'paint_viewport_css_px':geom[0],
                         'chromium_rgb':h(want),'native_rgb':h(actual),'frame_hash':h(got.stdout)})
        c.close(); browser.close()
    negatives=[
      ('duplicate-symbol',doc(symbol+symbol,'<use href="#mark"/>')),
      ('duplicate-host-id',doc(symbol,'<use href="#mark"/>').replace('id=graphic','id=mark')),
      ('nested-symbol-rejected',doc(symbol.replace('<path d=','<g><path d=',1).replace('</symbol>','</g></symbol>'),'<use href="#mark"/>')),
      ('path-shape-command-grammar',doc('', '<path d="M0 0L5"/>')),
      ('nonfinite-coordinate',doc('', '<path d="M0 0L5 1e999"/>')),
      ('external-reference-not-loaded',doc('', '<use href="https://fixture.invalid/source.svg#mark"/>')),
      ('special-inks-refuse',doc('', '<path fill="url(#paint)" d="M0 0h20v10z"/>')),
      ('invalid-viewBox',doc('', '<path d="M0 0h20v10z"/>',view='viewBox="0 0 0 -10"')),
      ('host-css-even-if-currentColor-unproved',doc('', '<path d="M0 0h20v10z"/>').replace('<head>','<head><style>path{fill:currentColor}</style>')),
      ('event-attribute',doc('', '<path onload="false" d="M0 0h20v10z"/>')),
    ]
    refusals=[]
    for name,body in negatives:
        got=subprocess.run(argv,input=body.encode(),capture_output=True,timeout=20)
        assert got.returncode and not got.stdout,(name,got.returncode,got.stdout[:35])
        refusals.append({'name':name,'source':h(body.encode()),'error':got.stderr.decode().splitlines()[-1]})
    a.output.write_text(json.dumps({'archive':ARCHIVE,'pin':PIN,'native':h(a.renderer.read_bytes()),'authored':len(checks)-len(stock),
                                   'archived_symbols_in_authored_hosts':len(stock),'rows':rows,'atomic_refusals':refusals},indent=2,sort_keys=True)+'\n')
    failures=[(r['name'],r.get('error')) for r in rows if not r['same']]
    print(json.dumps({'total':len(rows),'exact':len(rows)-len(failures),'failures':failures,'atomic_refusals':len(refusals)}))
    assert not failures
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    for name in ('renderer','chromium','archive','output'):p.add_argument('--'+name,type=lambda x:Path(x).resolve(),required=True)
    run(p.parse_args())
