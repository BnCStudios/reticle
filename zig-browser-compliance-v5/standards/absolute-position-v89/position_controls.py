"""Pixel-exact authored comparisons for anchor-free containing blocks."""
from __future__ import annotations
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
from urllib.parse import urlsplit
import argparse,json
from replay_position import CHROME,FONT,FONT_BOLD,AHEM,VIEW,sha,run,raster,pixels,mime

def setup():
    docs={}
    base='.rel{position:relative;left:7px;top:9px;margin-left:15px;width:120px;height:64px;border:4px solid red;padding:8px}.static{width:100px;padding:4px;border:2px solid blue}.target{position:absolute;width:20px;height:10px;background:lime}'
    for mode in ('relative','as-absolute','initial'):
        for depth in (1,2):
            for key,insets in [('start','left:25%;top:20px'),('end','right:15px;bottom:25%'),('mixed','left:32px;bottom:12px')]:
                css=base+'.target{'+insets+'}'
                child='<div class=target></div>'
                for level in range(depth):child=('<div class=static style="width:72px">' if level==0 and depth==2 else '<div class=static>')+child+'</div>'
                if mode=='relative':child='<div class=rel>'+child+'</div>'
                if mode=='as-absolute':
                    # Detached containing box receives a child without
                    # in-flow descendants, independent of normal layout.
                    css+=f'.outer{{position:absolute;left:{22+depth*12}px;top:{9+depth*3}px;width:120px;height:64px;border:4px solid red;padding:8px}}'
                    child='<div class=outer><div class=target></div></div>'
                docs[f'{mode}-{depth}-{key}']=(css,child)
    # Static-position x and y use the immediate normal-flow content
    # edge even when the actual absolute containing block is farther up.
    for owner in ('initial','relative'):
        for axis in ('x','y'):
            css=base+'.static{width:90px;height:40px;margin:11px 0 0 13px}.target{'+('top:30px' if axis=='x' else 'left:12px')+'}'
            child='<div class=static><div class=target></div></div>'
            if owner=='relative':child='<div class=rel>'+child+'</div>'
            docs[f'static-position-{owner}-{axis}']=(css,child)
    for pos in ('absolute','fixed'):
        for stack in ('start','end','auto'):
            offset={'start':'left:23px;top:41px','end':'right:23px;bottom:41px','auto':'left:auto;top:auto'}[stack]
            css=f'html{{position:{pos};width:40px;height:22px;border:5px solid red;background:yellow;{offset}}}'
            docs[f'root-{pos}-{stack}']=(css,'')
    def build(css,body):return ('<!doctype html><html><head><meta charset="utf-8"><style>body{margin:0}'+css+'</style></head><body>'+body+'</body></html>').encode()
    negatives={
        'inline-wrapper-unproved':(base+'.target{left:20px;top:20px}','<div class=rel><span><div class=target></div></span></div>'),
        'static-after-predecessor':(base+'.target{left:20px}.prior{height:8px}','<div class=static><div class=prior></div><div class=target></div></div>'),
        'detached-root-with-body-text':('html{position:absolute;left:20px;top:20px;width:100px;height:60px}','Visible body line'),
        'detached-root-with-box':('html{position:fixed;left:20px;top:20px;width:90px;height:60px} div{width:30px;height:30px;background:red}','<div></div>'),
        'nested-fixed-creates-stacking-context':(base+'.outer{position:fixed;width:120px;height:66px;top:20px;left:15px}.target{left:20px;top:20px}', '<div class=outer><div class=target></div></div>'),
        'nested-static-width-overflow-unproved':(base+'.target{left:32px;top:20px}','<div class=static><div class=static><div class=target></div></div></div>'),
        'contains-transform-unproved':(base+'.static{transform:translate(3px,4px)}.target{left:20px;top:20px}','<div class=static><div class=target></div></div>'),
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
                    assert out['state']=='refused' and out['reason'] in ('UnsupportedPositionContainingBlock','UnsupportedPositionScope','UnsupportedPositionStaticInset','UnsupportedNestedStyle','UnsupportedTranslationScope','NestedLayoutBlock','UnsupportedFixedScope','InvalidMetrics'),(k,out)
                    refusals[k]={'source_sha256':sha(body),'reason':out['reason']}
                ctx.close();chrome.close()
        finally:srv.shutdown();t.join()
    a.out.write_text(json.dumps({'native_sha256':sha(a.native.read_bytes()),'chromium_sha256':CHROME,'verified':sum(r.get('exact',False) for r in report.values()),'cases':report,'refusals':refusals},indent=2,sort_keys=True)+'\n')
    print(sum(r.get('exact',False) for r in report.values()),'/',len(report),'exact native/Chromium frames')
    print([(p,row) for p,row in report.items() if not row.get('exact')][:12])
if __name__=='__main__':main()
