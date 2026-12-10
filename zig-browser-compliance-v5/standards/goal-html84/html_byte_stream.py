"""Original WPT navigation bytes, exact HTTP headers, and native byte-to-tree proof."""
from __future__ import annotations
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import re
from pathlib import Path
from threading import Thread
import subprocess
from tempfile import TemporaryDirectory
from urllib.parse import urlsplit
from verify_wpt import CHROME, REV, sha, original, Proof

SCOPE='html/syntax/parsing-html-fragments/'
HARNESS = b"""
const checks=[];
function test(fn,name) {
 try { fn(); checks.push([name,true]); }
 catch(e) { checks.push([name,false,String(e)]); }
}
function assert_equals(a,b) { if(a!==b) throw Error(JSON.stringify([a,b])); }
window.addEventListener('load', () => {
 const target=document.querySelector('#box');
 const sheet=[...document.querySelectorAll('link[rel=stylesheet]')].map(el=>el.getAttribute('href'));
 const root=document.createElement('pre');
 root.id='result';
 root.textContent=JSON.stringify({encoding:document.characterSet.toLowerCase(),
     boxClass:target.className, parentClasses:target.parentNode.className, boxWidth:target.offsetWidth, sheet, checks});
 document.body.append(root);
});
"""

def main():
 p=argparse.ArgumentParser()
 for k in ('wpt','chromium','native','out'):p.add_argument('--'+k,type=Path,required=True)
 a=p.parse_args()
 assert sha(a.chromium.read_bytes())==CHROME
 manifest=json.loads((Path(__file__).with_name('wpt-blobs.json')).read_text())
 names=sorted(n for n in manifest if n.startswith(SCOPE+'the-input-byte-stream-') and n.endswith('.html'))
 assert len(names)==11
 css={k:original(a.wpt,k,manifest) for k in manifest if k.startswith(SCOPE+'support/') and k.endswith('.css')}
 docs={}
 for n in names:
  data=original(a.wpt,n,manifest)
  content_type='text/html'
  if n+'.headers' in manifest:
   header=original(a.wpt,n+'.headers',manifest).decode('ascii').strip()
   k,content_type=header.split(': ',1)
   assert k.lower()=='content-type'
  # These byte-hashed originals were reviewed. The single script is a CSS width assertion.
  text=data.decode('utf-16' if data.startswith((b'\xff\xfe',b'\xfe\xff')) else 'utf-8-sig')
  assert len(re.findall(r'(?is)<script(?:\s[^>]*)?>(.*?)</script>',text))==3
  assert 'assert_equals(document.getElementById(\'box\').offsetWidth, 100)' in text
  docs[n]=(data,content_type)

 class Handler(BaseHTTPRequestHandler):
  def do_GET(self):
   assert self.client_address[0]=='127.0.0.1'
   path=urlsplit(self.path).path
   if path=='/resources/testharness.js':buf,typ=HARNESS,'application/javascript; charset=utf-8'
   elif path=='/resources/testharnessreport.js':buf,typ=b'','application/javascript; charset=utf-8'
   elif path[1:] in docs:buf,typ=docs[path[1:]]
   elif path[1:] in css:buf,typ=css[path[1:]],'text/css'
   else:
    self.send_error(404)
    return
   self.send_response(200)
   self.send_header('Content-Type',typ)
   self.send_header('Content-Security-Policy',"default-src 'none'; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'")
   self.send_header('Content-Length',str(len(buf)))
   self.end_headers()
   self.wfile.write(buf)
  def log_message(self,*args):pass
 rows=[]
 with ThreadingHTTPServer(('127.0.0.1',0),Handler) as srv:
  worker=Thread(target=srv.serve_forever,daemon=True);worker.start()
  try:
   for n,(raw,ctype) in docs.items():
    with TemporaryDirectory(prefix='wpt-nav-byte-input-') as td:
     chrome=subprocess.run([a.chromium,'--headless','--disable-background-networking','--no-first-run',
       '--disable-sync','--no-proxy-server','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1',
       '--dump-dom','--user-data-dir='+td,'http://127.0.0.1:'+str(srv.server_port)+'/'+n],
       capture_output=True,timeout=20)
     if chrome.returncode: raise RuntimeError(chrome.stderr.decode(errors="replace"))
    trace=Proof()
    trace.feed(chrome.stdout.decode())
    ref=json.loads(trace.text)
    transport=ctype.split('charset=',1)[1] if 'charset=' in ctype else '-'
    result=subprocess.run([a.native,'snapshot-html-bytes',transport,'windows-1252','enabled'],
        input=raw,capture_output=True,timeout=15,check=True)
    diag=json.loads(result.stdout)
    native_rows=diag['observation']['rows']
    attr=lambda node,name:next((v['value'] for v in node['attributes'] if v['name']==name),None)
    target=next(r for r in native_rows if r['kind']=='element' and attr(r,'id')=='box')
    semantic=attr(target,'class')
    owner=attr(native_rows[target['parent']],'class')
    assert len(ref['checks'])==1
    upstream_ref=all(x[1] for x in ref['checks'])
    pins_css=[{'path':name,'sha256':sha(css[SCOPE+name])} for name in ref['sheet']]
    assert len(pins_css)==1
    target_selector=re.search(r'\.test div(?:#box)?\.([^\s{]+)\s*\{',css[SCOPE+ref['sheet'][0]].decode())[1]
    matches_dependency=semantic==target_selector and owner=='test' and target['value']=='div'
    exact=upstream_ref and ref['boxWidth']==100 and ref['boxClass']==semantic and ref['parentClasses']==owner and ref['encoding']==diag['encoding'] and matches_dependency
    rows.append({'file':n,'source_sha256':sha(raw),'content_type':ctype,'css':pins_css,'chromium':ref,
      'zig':{'encoding':diag['encoding'],'provenance':diag['provenance'],'box_class':semantic,'parent_class':owner},
      'matches_encoding_and_tree':exact,'matches_original_css_predicate':matches_dependency})
  finally:
   srv.shutdown()
   worker.join()
 a.out.write_text(json.dumps({'native_is_layout_test':False,'wpt_revision':REV,'chromium_sha256':CHROME,'cases':rows},
                             sort_keys=True,ensure_ascii=False,indent=2)+'\n')
 print(sum(x['matches_encoding_and_tree'] for x in rows),'/',len(rows),'exact original HTML encoding/tree projections')
 for x in rows:
  print(x['file'],x['chromium']['encoding'],x['zig']['encoding'],x['matches_encoding_and_tree'])
if __name__=='__main__':main()
