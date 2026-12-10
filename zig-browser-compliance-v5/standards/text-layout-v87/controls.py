"""Exact Ahem pixels for end-of-paragraph and mandatory-break alignment."""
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
    for width in (80,90,100):
        for text_align in ('left','center','right','justify'):
            for last in ('auto','justify','right','center','left'):
                # A trailing explicit break must align its prior line just
                # like the real end; a width-induced line does not.
                css=f'div{{width:{width}px;text-align:{text_align};text-align-last:{last}}}'
                docs[f'{width}-{text_align}-{last}']=(css,'<div>AA AA AA AA AA<br>AA AA</div>')
    docs['last-inherits']=('body{text-align-last:right}div{width:90px;text-align:center}','<div>AA AA AA AA AA</div>')
    docs['last-resets']=('body{text-align-last:right}div{width:90px;text-align:center;text-align-last:initial}','<div>AA AA AA AA AA</div>')
    docs['last-var']=('div{--q:right;width:90px;text-align:center;text-align-last:var(--q)}','<div>AA AA AA AA AA</div>')
    docs['last-justification-no-slots']=('div{width:90px;text-align-last:justify}','<div>AA</div>')
    docs['last-pre-line']=('div{white-space:pre-line;width:90px;text-align-last:center}','<div>AA AA AA\nAA</div>')
    docs['last-invalid-does-not-win']=('div{width:90px;text-align-last:right;text-align-last:garbage}','<div>AA</div>')
    for count in (2,3):
        for gap in (0,10):
            for last in ('right','center','justify'):
                width=count*50+(count-1)*gap
                css=f'.columns{{width:{width}px;column-count:{count};column-gap:{gap}px;border:2px solid red}}.fragment{{text-align-last:{last}}}'
                word=('AA '*11).strip()
                docs[f'column{count}-gap{gap}-last{last}']=(css,'<div class=columns><div class=fragment>'+word+'</div></div>')

    prefix='<!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="/fonts/ahem.css"><style>body{margin:0}div{font:10px/1 Ahem;color:black}'
    return {'/'+k+'.html':(prefix+css+'</style></head><body>'+body+'</body></html>').encode() for k,(css,body) in docs.items()}
def main():
    arg=argparse.ArgumentParser()
    for k in ('chromium','wpt','baseline','native','font','bold','out'):arg.add_argument('--'+k,type=Path,required=True)
    a=arg.parse_args()
    assert sha(a.chromium.read_bytes())==CHROME and sha(a.font.read_bytes())==FONT and sha(a.bold.read_bytes())==FONT_BOLD
    docs=setup()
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
                ctx.close();chrome.close()
        finally:srv.shutdown();t.join()
    a.out.write_text(json.dumps({'native_sha256':sha(a.native.read_bytes()),'chromium_sha256':CHROME,'verified':sum(r.get('exact',False) for r in report.values()),'cases':report},indent=2,sort_keys=True)+'\n')
    print(sum(r.get('exact',False) for r in report.values()),'/',len(report),'exact native/Chromium frames')
    print([(p,row) for p,row in report.items() if not row.get('exact')][:12])
if __name__=='__main__':main()
