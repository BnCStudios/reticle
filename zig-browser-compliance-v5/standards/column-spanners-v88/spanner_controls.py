"""RGB proof for independent column sets and in-flow full-width spanners."""
from __future__ import annotations
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
from urllib.parse import urlsplit
import argparse,json
from replay_multicol import CHROME,FONT,FONT_BOLD,AHEM,VIEW,sha,run,raster,pixels,mime

def setup():
    docs={}
    prefix='<!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="/fonts/ahem.css"><style>body{margin:0;background:white}div{font:10px/1 Ahem}.red{background:#f00;height:60px}.green{background:#0f0;height:42px}.span{column-span:all;background:#00f;height:18px}'
    for count in (2,3):
        for gap in (0,10,20):
            for form in ('between','consecutive','ending','beginning'):
                width=count*60+(count-1)*gap
                css=f'.columns{{width:{width}px;column-count:{count};column-gap:{gap}px;border:2px solid black}}'
                if gap:
                    css+='.columns{column-rule:4px solid purple}'
                r='<div class=red></div>';g='<div class=green></div>';x='<div class=span></div>'
                parts={'between':r+x+g,'consecutive':r+x+x+g,'ending':r+x,'beginning':x+g}
                body='<div class=columns>'+parts[form]+'</div><div style="background:orange;width:12px;height:10px"></div>'
                docs[f'columns{count}-gap{gap}-{form}']=(css,body)
    # Text groups break independently around the spanner. The actual
    # final visible line still follows each child's own style.
    for font in (10,20):
        for place in ('first','both'):
            css=f'.columns{{width:132px;column-count:2;column-gap:12px}}.text{{font:{font}px/1 Ahem;text-align-last:right}}'
            text='<div class=text>'+(('AA ' if font==10 else 'A ')*11).strip()+'</div>'
            other=text if place=='both' else '<div class=green></div>'
            docs[f'text-{font}-{place}']=(css,'<div class=columns>'+text+'<div class=span></div>'+other+'</div>')
    for top,bottom,next_top in ((4,8,12),(8,12,3),(0,11,0)):
        css=f'.columns{{width:132px;column-count:2;column-gap:12px;column-rule:4px solid purple}}.first{{margin-top:{top}px;margin-bottom:{bottom}px}}.next{{margin-top:{next_top}px}}'
        docs[f'adjacent-positive-margins-{top}-{bottom}-{next_top}']=(css,'<div class=columns><div class=red></div><div class="span first"></div><div class="span next"></div><div class=green></div></div>')
    docs['auto-fill-before-spanning'] = ('.columns{width:132px;column-count:2;column-gap:12px;column-fill:auto;column-rule:4px solid purple}',
        '<div class=columns><div class=red></div><div class=span></div></div>')
    docs['fixed-residual-auto-fill'] = ('.columns{width:132px;height:80px;column-count:2;column-gap:12px;column-fill:auto}.green{height:150px}',
        '<div class=columns><div class=span></div><div class=green></div></div>')
    docs['spanner-overflows-inline-width'] = ('.columns{width:132px;height:80px;column-count:2;column-gap:0;column-fill:auto}.span{width:150px}.green{height:130px}',
        '<div class=columns><div class=span></div><div class=green></div></div>')
    for h in ('auto','80px','100px'):
        for fill in ('auto','balance'):
            css=f'.columns{{width:132px;height:{h};column-count:2;column-gap:12px;column-fill:{fill};column-rule:4px solid purple}}.green{{height:60px}}'
            docs[f'serial-sets-{h}-{fill}']=(css,'<div class=columns><div class=red></div><div class=span></div><div class=green></div></div>')
    def build(css,body):return (prefix+css+'</style></head><body>'+body+'</body></html>').encode()
    negatives={
        'insufficient-fixed-fragmentainer':('.columns{width:132px;column-count:2;column-gap:12px;height:30px}', '<div class=columns><div class=red></div><div class=span></div></div>'),
        'nested-spanner':('.columns{width:132px;column-count:2;column-gap:12px}', '<div class=columns><div><div class=span></div></div></div>'),
        'fractional-band-paint':('.columns{width:180px;column-count:3;column-gap:0}.green{height:40px}', '<div class=columns><div class=span></div><div class=green></div></div>'),
        'fractional-cell-ink':('.columns{width:132px;column-count:2;column-gap:12px}.text{font:12px/1 Ahem}',
            '<div class=columns><div class=text>AA AA AA AA AA AA AA AA AA AA AA</div><div class=span></div></div>'),
        'mixed-anonymous-column-run':('.columns{width:132px;column-count:2;column-gap:12px}', '<div class=columns>AA AA<div class=span></div></div>'),
        'positioned-spanner':('.columns{width:132px;column-count:2;column-gap:12px}.span{position:relative}', '<div class=columns><div class=span></div></div>'),
    }
    return ({'/'+k+'.html':build(css,body) for k,(css,body) in docs.items()},
            {k:build(css,body) for k,(css,body) in negatives.items()})
def main():
    arg=argparse.ArgumentParser()
    for k in ('chromium','wpt','baseline','native','font','bold','out'):arg.add_argument('--'+k,type=Path,required=True)
    a=arg.parse_args()
    assert sha(a.chromium.read_bytes())==CHROME and sha(a.font.read_bytes())==FONT and sha(a.bold.read_bytes())==FONT_BOLD
    docs,negatives=setup()
    assets={'/fonts/'+x:(a.wpt/'fonts'/x).read_bytes() for x in ('Ahem.ttf','ahem.css')}
    assert sha(assets['/fonts/Ahem.ttf'])==AHEM
    class Server(BaseHTTPRequestHandler):
        def do_GET(self):
            p=urlsplit(self.path).path
            body=docs.get(p,assets.get(p))
            if body is None:return self.send_error(404)
            self.send_response(200);self.send_header('Content-Type',mime(p));self.send_header('Content-Length',str(len(body)))
            self.send_header('Content-Security-Policy',"default-src 'none'; style-src 'self' 'unsafe-inline'; font-src 'self'; script-src 'none'")
            self.end_headers();self.wfile.write(body)
        def log_message(self,*_):pass
    from playwright.sync_api import sync_playwright
    report={}
    refusals={}
    with ThreadingHTTPServer(('127.0.0.1',0),Server) as srv,TemporaryDirectory() as temp:
        t=Thread(target=srv.serve_forever,daemon=True);t.start();root=Path(temp)
        host=f'http://127.0.0.1:{srv.server_port}'
        try:
            with sync_playwright() as pw:
                chrome=pw.chromium.launch(executable_path=str(a.chromium),headless=True,chromium_sandbox=True,
                    args=['--disable-background-networking','--disable-sync','--no-proxy-server',
                          '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1'])
                ctx=chrome.new_context(viewport={'width':VIEW[0],'height':VIEW[1]},device_scale_factor=1,java_script_enabled=False,service_workers='block')
                ctx.route('**/*',lambda r:r.continue_() if r.request.method=='GET' and r.request.url.startswith(host+'/') and
                       (urlsplit(r.request.url).path in docs or urlsplit(r.request.url).path in assets) else r.abort())
                page=ctx.new_page()
                for path,data in docs.items():
                    native=run(a.native,a,path,data,False,root)
                    before=run(a.baseline,a,path,data,False,root)
                    if native['state']!='admitted':
                        report[path]={'native':native};continue
                    image=raster(native['image'])
                    response=page.goto(host+path,wait_until='load',timeout=6000);assert response and response.ok
                    expected=pixels(page.screenshot(timeout=6000))
                    report[path]={'source_sha256':sha(data),'native_rgb_sha256':sha(image),'chromium_rgb_sha256':sha(expected),
                                  'exact':image==expected,'baseline':before['state'],
                                  'first_difference':next((i//3 for i,(x,y) in enumerate(zip(image,expected)) if x!=y),None)}
                for k,body in negatives.items():
                    out=run(a.native,a,k,body,False,root)
                    assert out['state']=='refused' and out['reason'] in ('UnsupportedMulticolScope','UnsupportedNestedFlow','UnsupportedBodyMarginCollapse','UnsupportedColumnGeometry'),(k,out)
                    refusals[k]={'source_sha256':sha(body),'reason':out['reason']}
                ctx.close();chrome.close()
        finally:srv.shutdown();t.join()
    a.out.write_text(json.dumps({'native_sha256':sha(a.native.read_bytes()),'chromium_sha256':CHROME,'verified':sum(r.get('exact',False) for r in report.values()),'cases':report,'refusals':refusals},indent=2,sort_keys=True)+'\n')
    print(sum(r.get('exact',False) for r in report.values()),'/',len(report),'exact native/Chromium frames')
    print([(p,row) for p,row in report.items() if not row.get('exact')][:12])
if __name__=='__main__':main()
