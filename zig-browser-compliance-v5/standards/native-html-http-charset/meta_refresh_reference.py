"""Actual inert/passive Chromium document metadata probes over existing loopback."""
import argparse
import importlib.util
import json
from hashlib import sha256
from pathlib import Path
import resource
from playwright.sync_api import sync_playwright

def main():
 p=argparse.ArgumentParser()
 for key in ('runner','chromium','native','font','output'):
  p.add_argument('--'+key,type=Path,required=True)
 p.add_argument('--guarded',action='store_true',help='Require the native parsed-pragma guard to be installed.')
 a=p.parse_args()
 resource.setrlimit(resource.RLIMIT_STACK,(8192*1024,8192*1024))
 spec=importlib.util.spec_from_file_location('gate',a.runner)
 g=importlib.util.module_from_spec(spec);spec.loader.exec_module(g)
 active='<META Http-Equiv="ReFrEsH" content="0;url=transport-le.html">'
 meta_cases={'active':active,
             'entity':'<meta http-equiv="refr&#101;sh" content="0;url=transport-le.html">',
             'first-wins-active':'<meta http-equiv=refresh http-equiv=content-type content="0;url=transport-le.html">',
             'first-wins-inert':'<meta http-equiv=content-type http-equiv=refresh content="0;url=transport-le.html">',
             'whitespace-keyword':'<meta http-equiv="  refresh  " content="0;url=transport-le.html">',
             'inert-comment':'<!-- '+active+' -->',
             'inert-template':'<template>'+active+'</template>',
             'content-type':'<meta http-equiv=content-type content="text/html; charset=utf-8">'}
 expected={'active','entity','first-wins-active'}
 for name,meta in meta_cases.items():
  path=f'/docs/meta-{name}.html'
  g.ROUTES[path]=g.response(g.document('Open held','transport-le.html','root.css',meta).encode('utf-16-le'),
                            'text/html; charset=UTF-16LE')
 assert sha256(a.chromium.read_bytes()).hexdigest()==g.CHROME
 results={}
 with g.fixture() as (port,requests), sync_playwright() as pw, pw.chromium.launch(
      executable_path=str(a.chromium),chromium_sandbox=True,args=['--no-proxy-server','--disable-sync',
      '--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost']) as b:
  c=b.new_context(service_workers='block',java_script_enabled=False)
  origin=f'http://127.0.0.1:{port}'
  c.route('**/*',lambda r:r.continue_() if r.request.method=='GET' and r.request.url in
          {origin+x for x in g.ROUTES} else r.abort())
  for name in meta_cases:
   route=f'/docs/meta-{name}.html'
   requests.clear()
   pg=c.new_page();pg.goto(origin+route)
   if name in expected:pg.wait_for_url(origin+g.START)
   else:pg.locator('#target').wait_for()
   got=pg.url.removeprefix(origin);pg.close()
   assert got==(g.START if name in expected else route), (name,got)
   chrome_requests=requests[:];requests.clear()
   native=g.single(a.native,a.font,port,route,'--http-html-bytes')
   if a.guarded:
    if name in expected:
     assert native['exit']!=0 and native['stdout_bytes']==0 and native['error'].endswith('UnsupportedDocumentRefresh'),native
     assert requests==[route],requests
    elif name=='inert-template':
     # Used only to test that the pragma checker does not falsely block
     # disconnected metadata. Layout's unchanged strict template hold wins.
     assert native['exit']!=0 and native['error'].endswith('UncertifiedStylesheet') and requests==[route],native
    else:
     assert native['exit']==0 and native['stdout_bytes']>0 and requests==[route,'/docs/root.css'],native
   results[name]={'chrome_path':got,'chrome_requests':chrome_requests,'native':native,'native_requests':requests[:],
                  'input_sha256':g.sha(g.ROUTES[route][3])}
 a.output.write_text(json.dumps(results,indent=2,sort_keys=True)+'\n')
if __name__=='__main__':main()
