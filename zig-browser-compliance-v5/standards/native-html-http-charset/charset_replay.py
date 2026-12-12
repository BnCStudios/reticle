"""Exact WPT charset cases over immutable localhost wire; no page/source rewriting.

Optional pinned native command exercises existing shipping HTTP bytes mode.
BOM/charset diagnostics and normalized document identity aren't rendered WPT passes.
"""
from collections import Counter
import argparse
from hashlib import sha256
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
from threading import Thread

from PIL import Image
from playwright.sync_api import sync_playwright

PIN='87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
CHROME='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
DEFAULT_NATIVE='857c069e9ab68ca9d533cf9078173bf744a06a4c6450c13b26e9b20addc0348a'
PATTERN=re.compile(rb'<link rel="(mismatch|match)" href="(references/[^"]+)">')
EXPECTED_GAIN={'after-1kb.html','after-head-in-1kb-crlf.html','after-head-in-1kb.html','ncr.html'}
sha=lambda b:sha256(b).hexdigest()

def run(wpt,chrome,baseline,candidate,out,expected_baseline):
 assert wpt.name=='wpt-'+PIN and sha(chrome.read_bytes())==CHROME
 path=wpt/'html/syntax/charset'
 routes={'/html/syntax/charset/'+str(f.relative_to(path)):f.read_bytes() for f in path.rglob('*.html') if f.parent.name!='resources'}
 pairs={}
 for route,body in routes.items():
   if m:=PATTERN.search(body):pairs[route]=(m[1].decode(),'/html/syntax/charset/'+m[2].decode())
 assert len(pairs)==22 and all(r in routes for _,r in pairs.values())
 class Serve(BaseHTTPRequestHandler):
    def do_GET(self):
      if self.path not in routes:self.send_error(404);return
      data=routes[self.path]
      self.send_response(200); self.send_header('Content-Type','text/html')
      self.send_header('Content-Length',str(len(data))); self.end_headers();self.wfile.write(data)
    def log_message(self,*_):pass
 server=ThreadingHTTPServer(('127.0.0.1',0),Serve)
 Thread(target=server.serve_forever,daemon=True).start()
 origin='http://127.0.0.1:'+str(server.server_port)
 result={'wpt_pin':PIN,'chromium_sha256':CHROME,'cases':{}}
 try:
  with sync_playwright() as p:
    browser=p.chromium.launch(executable_path=str(chrome),chromium_sandbox=True,args=['--no-proxy-server','--disable-sync','--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost'])
    for scripts in (False,True):
      context=browser.new_context(viewport={'width':800,'height':448},device_scale_factor=1,java_script_enabled=scripts,service_workers='block')
      context.route('**/*',lambda r:r.continue_() if r.request.url.startswith(origin+'/') else r.abort())
      page=context.new_page()
      def observe(route):
          raw=routes[route]
          wire=HTTPConnection('127.0.0.1',server.server_port)
          try:
             wire.request('GET',route);response=wire.getresponse()
             assert response.status==200 and response.read()==raw
          finally:wire.close()
          response=page.goto(origin+route)
          assert response and response.status==200 and response.headers['content-type']=='text/html' and response.headers['content-length']==str(len(raw))
          obs=page.evaluate('''()=>({encoding:document.characterSet,title:document.title,paragraphs:[...document.querySelectorAll('p')].map(n=>n.textContent)})''')
          pixels=Image.open(BytesIO(page.screenshot(animations='disabled'))).convert('RGB')
          return {**obs,'sha256':sha(raw),'bytes':len(raw),'rgb_sha256':sha(pixels.tobytes())}
      for route,(mode,ref) in sorted(pairs.items()):
        original=observe(route);reference=observe(ref)
        assert (original['rgb_sha256']==reference['rgb_sha256'])==(mode=='match'),route
        item=result['cases'].setdefault(route,{'expected_relation':mode,'reference':ref})
        item[str(scripts)]={'original':original,'reference':reference}
      context.close()
    browser.close()
  font=Path('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
  assert sha(font.read_bytes())=='89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d'
  for binary,name in ((baseline,'baseline'),(candidate,'candidate')):
    if binary is None:continue
    result[name+'_sha256']=sha(binary.read_bytes())
    if name=='baseline':assert result[name+'_sha256']==expected_baseline
    for route,item in result['cases'].items():
      observations={}
      for label,target in (('original',route),('reference',item['reference'])):
        proc=subprocess.run([str(binary),str(server.server_port),'--document-path',target,'--http-html-bytes','--certify-static','--standards-body-flow','--font-regular',str(font),'--viewport','800','448'],capture_output=True,timeout=15)
        err=proc.stderr.decode(errors='replace')
        m=re.search(r'HTML byte input: (\S+) via (\S+); (\d+) response bytes, (\d+) UTF-8 bytes',err)
        assert m and int(m[3])==len(routes[target]),(target,err)
        data={'encoding':m[1],'provenance':m[2],'source_bytes':int(m[3]),'decoded_bytes':int(m[4]),'native_frame':proc.returncode==0}
        if proc.returncode:assert proc.stdout==b''; data['refused']=err.strip().splitlines()[-1]
        else:
          accepted=json.loads(proc.stdout)
          data['decoded_document_sha256']=accepted['certificate']['document_sha256']
          data['svg_sha256']=sha(accepted['svg'].encode())
        observations[label]=data
      item[name]=observations
  if baseline and candidate:
    gain=set()
    for route,item in result['cases'].items():
      expected=item['False']['original']['encoding'].lower()
      old=item['baseline']['original']['encoding'].lower(); new=item['candidate']['original']['encoding'].lower()
      if old!=expected and new==expected:gain.add(route.rsplit('/',1)[1])
      if old==expected:assert new==expected,route
      # Existing static renderer refusals stay explicit unless independently addressed.
      if not item['baseline']['original']['native_frame']:assert not item['candidate']['original']['native_frame'],route
    assert gain==EXPECTED_GAIN,gain
    result['native_decoder_gains']=sorted(gain)
 finally:
  server.shutdown();server.server_close()
 out.write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
 print('Pinned Chromium 22/22 original WPT relations in both modes; native decoding gains',result.get('native_decoder_gains','not evaluated'),'; no native WPT credit')

if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__)
 for n in ('wpt','chrome','out'):p.add_argument('--'+n,type=Path,required=True)
 for n in ('baseline','candidate'):p.add_argument('--'+n,type=Path)
 p.add_argument('--baseline-sha256',default=DEFAULT_NATIVE)
 a=p.parse_args()
 run(a.wpt.resolve(),a.chrome.resolve(),a.baseline.resolve() if a.baseline else None,a.candidate.resolve() if a.candidate else None,a.out,a.baseline_sha256)
