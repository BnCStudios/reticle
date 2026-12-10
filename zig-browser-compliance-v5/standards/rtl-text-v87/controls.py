"""Chromium RTL placements and line starts for the admitted single strong L run."""
from __future__ import annotations
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
from urllib.parse import urlsplit
import argparse,json
from replay import CHROME,FONT,FONT_BOLD,AHEM,VIEW,sha,run,raster,pixels,mime

def setup():
    docs={}
    prefix='<!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="/fonts/ahem.css"><style>body{margin:0}div{font:10px/1 Ahem;color:black}.a{color:red}.b{color:green}'
    # Distinct colors on the inline runs make their visual order observable
    # even though Ahem deliberately gives the letters equal geometry.
    red='<span class=a>AAA</span>'
    green='<span class=b>BBB</span>'
    pair=red+' '+green
    for css_dir in ('html','css','inherited','ltr-override'):
        for align in ('start','end','left','right','center'):
            for wrapping in ('single','soft','forced'):
                words=pair if wrapping=='single' else pair+' '+green+' '+red if wrapping=='soft' else pair+'<br>'+red+' '+green
                css=f'.target{{width:100px;text-align:{align}}}'
                if css_dir=='html':
                    body='<div class=target dir=rtl>'+words+'</div>'
                elif css_dir=='css':
                    css+='.target{--orientation:rtl;direction:var(--orientation)}'
                    body='<div class=target>'+words+'</div>'
                else:
                    css+='.outer{width:154px;border:2px solid blue}.target{margin:0 12px 0 8px}'
                    attr=' dir=ltr' if css_dir=='ltr-override' else ''
                    body='<div class=outer dir=rtl><div class=target'+attr+'>'+words+'</div></div>'
                docs[f'{css_dir}-{align}-{wrapping}']=(css,body)
    docs['rtl-last-start']=('.target{width:100px;text-align:left;text-align-last:start}',
        '<div class=target dir=rtl>'+pair+' '+green+' '+red+'</div>')
    docs['rtl-last-end']=('.target{width:100px;text-align:right;text-align-last:end}',
        '<div class=target dir=rtl>'+pair+' '+green+' '+red+'</div>')
    docs['rtl-body'] = ('body{direction:rtl}.target{width:100px;margin:0 10px 0 20px;text-align:start}',
        '<div class=target>'+pair+'</div>')
    docs['author-overrides-html']=('.target{width:100px;direction:ltr}',
        '<div class=target dir=rtl>'+pair+'</div>')
    def build(css,body):return (prefix+css+'</style></head><body>'+body+'</body></html>').encode()
    negatives={
        'rtl-weak-numbers':('', '<div dir=rtl>ABC 23 DEF</div>'),
        'rtl-punctuation':('', '<div dir=rtl>ABC (DEF)</div>'),
        'rtl-hebrew':('', '<div dir=rtl>ABC שלום DEF</div>'),
        'direction-auto':('', '<div dir=auto>ABC DEF</div>'),
        'opposite-inline-isolate':('', '<div dir=rtl>ABC <span dir=ltr>DEF</span> ABC</div>'),
        'same-inline-isolate':('', '<div dir=rtl>ABC <span dir=rtl>DEF</span> ABC</div>'),
        'inline-isolate-within-ltr':('', '<div>ABC <span dir=rtl>DEF</span> ABC</div>'),
        'bdo':('', '<div dir=rtl>ABC <bdo dir=ltr>DEF</bdo> ABC</div>'),
        'rtl-preserved-text':('div{white-space:pre}', '<div dir=rtl>ABC  DEF</div>'),
        'rtl-display-flex':('div{display:flex}', '<div dir=rtl>ABC DEF</div>'),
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
                    assert out['state']=='refused' and out['reason'] in ('UnsupportedTextDirection','UnsupportedFlexAnonymousItem'),(k,out)
                    refusals[k]={'source_sha256':sha(body),'reason':out['reason']}
                ctx.close();chrome.close()
        finally:srv.shutdown();t.join()
    a.out.write_text(json.dumps({'native_sha256':sha(a.native.read_bytes()),'chromium_sha256':CHROME,'verified':sum(r.get('exact',False) for r in report.values()),'cases':report,'refusals':refusals},indent=2,sort_keys=True)+'\n')
    print(sum(r.get('exact',False) for r in report.values()),'/',len(report),'exact native/Chromium frames')
    print([(p,row) for p,row in report.items() if not row.get('exact')][:12])
if __name__=='__main__':main()
