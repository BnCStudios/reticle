"""Byte-exact authored whole-run Cyrillic fixtures and independent Chromium observation."""
import argparse,json,re,os
from hashlib import sha256
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
from playwright.sync_api import sync_playwright

PATH=Path(__file__).resolve().parent
FONT=Path('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
FONT_SHA='89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d'
CHROME_SHA='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
sha=lambda b:sha256(b).hexdigest()
assert sha(FONT.read_bytes())==FONT_SHA
def source(markup, *, enc='utf-8', lang=None, attrs='', css=''):
    root='<html'+(' lang="'+lang+'"' if lang else '')+'>'
    head='<!doctype html>'+root+'<head>'
    if enc=='windows-1251':head+=' '*1100
    head+='<meta charset="'+enc+'"></head>'
    return (head+'<body><p id="probe" style="font-family:Noto Sans;font-size:16px;line-height:24px'+css+'"'+attrs+'>'+markup+'</p></body></html>').encode(enc)
ROUTES={
 '/late-real-zhe':source('ж',enc='windows-1251'),
 '/same-utf8-zhe':source('ж'),
 '/right-aligned-zhe':source('ж',enc='windows-1251',css=';width:100px;text-align:right'),
 '/russian-zhe':source('ж',lang='ru'),
 '/serbian-zhe':source('ж',lang='sr'),
 '/russian-be':source('б',lang='ru'),
 '/serbian-be':source('б',lang='sr'),
 '/cyrl-active-pair':source('Ту',lang='ru'),
 '/cyrl-active-mark':source('ж\u0301',lang='ru'),
 '/cyrl-composition':source('е\u0308',lang='ru'),
 '/mixed-lookalike':source('жa',lang='ru'),
 '/cross-element':source('<span>ж</span><span>&#x301;</span>',lang='ru'),
 '/rtl':source('ж',lang='ru',attrs=' dir="rtl"'),
}
def run(chrome):
 assert sha(chrome.read_bytes())==CHROME_SHA
 class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
      if self.path not in ROUTES:self.send_error(404);return
      b=ROUTES[self.path]
      self.send_response(200);self.send_header('Content-Type','text/html');self.send_header('Content-Length',str(len(b)));self.end_headers();self.wfile.write(b)
    def log_message(self,*_):pass
 server=ThreadingHTTPServer(('127.0.0.1',0),Handler)
 Thread(target=server.serve_forever,daemon=True).start()
 origin='http://127.0.0.1:'+str(server.server_port)
 result={}
 try:
  with sync_playwright() as p:
    b=p.chromium.launch(executable_path=str(chrome),chromium_sandbox=True,args=['--no-proxy-server','--disable-sync','--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost'])
    c=b.new_context(viewport={'width':192,'height':96},device_scale_factor=1,java_script_enabled=False,service_workers='block',locale='en-US')
    c.route('**/*',lambda r:r.continue_() if r.request.url.startswith(origin+'/') else r.abort())
    page=c.new_page();cdp=c.new_cdp_session(page);cdp.send('DOM.enable');cdp.send('CSS.enable')
    for route,data in ROUTES.items():
       r=page.goto(origin+route);assert r.status==200 and r.headers.get('content-length')==str(len(data))
       dom=cdp.send('DOM.getDocument')['root']['nodeId']
       node=cdp.send('DOM.querySelector',{'nodeId':dom,'selector':'#probe'})['nodeId']
       fonts=cdp.send('CSS.getPlatformFontsForNode',{'nodeId':node})['fonts']
       values=page.evaluate("""()=>{const elem=document.querySelector('#probe'), range=document.createRange();
           range.selectNodeContents(elem); const box=range.getBoundingClientRect(), s=getComputedStyle(elem);
           return {encoding:document.characterSet, text:elem.textContent, scalars:Array.from(elem.textContent,x=>x.codePointAt(0)), width:box.width, direction:s.direction, family:s.fontFamily, fontSize:s.fontSize, inkBox:[box.x,box.y,box.width,box.height]};}""")
       result[route]={'sha256':sha(data),'bytes':len(data),'fonts':fonts,**values}
       assert all(f['familyName']=='Noto Sans' and f['postScriptName']=='NotoSans-Regular' for f in fonts),fonts
    b.close()
 finally:server.shutdown();server.server_close()
 for route in ('/late-real-zhe','/same-utf8-zhe','/russian-zhe','/serbian-zhe'):
  assert result[route]['scalars']==[0x436] and result[route]["width"]==12.015625,(route,result[route])
 assert result['/late-real-zhe']['encoding']=='windows-1251'
 assert result['/same-utf8-zhe']['encoding']=='UTF-8'
 assert result['/right-aligned-zhe']['inkBox'][0]==108-769/64
 assert result['/russian-be']['width']!=result['/serbian-be']['width']
 return {'schema':1,'chromium_sha':CHROME_SHA,'font_sha':FONT_SHA,'scope':'authored Chromium reference, not native proof, WPT or full image parity','cases':result}
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('--chrome',type=Path,required=True);a=p.parse_args()
 print(json.dumps(run(a.chrome.resolve()),ensure_ascii=False,indent=2))
