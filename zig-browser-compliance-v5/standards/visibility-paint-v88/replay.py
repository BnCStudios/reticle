"""Replay exact original single-leaf color/cascade reftests, including explicit WPT fuzzy budgets."""
import argparse, hashlib, importlib.util, json, re, sys, traceback
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from urllib.parse import quote
p=argparse.ArgumentParser(description=__doc__)
for arg in ('root','standards','ledger','candidate','chromium','output'):
 p.add_argument('--'+arg,type=Path,required=True)
p.add_argument('--baseline',type=Path)
p.add_argument('--families',nargs='+',default=['css-color','css-cascade','css-color-adjust','css-variables'])
p.add_argument('--jobs',type=int,default=6)
p.add_argument('--prefix',nargs='+',default=['css/'])
p.add_argument('--pathname-regexp',default=r'(?<![a-z-])visibility(?:[-.]|$)|/visibility-')
p.add_argument('--native-only',action='store_true')
p.add_argument('--stock-ahem',action='store_true')
p.add_argument('--reference-all',action='store_true')
p.add_argument('--pick',type=Path)
a=p.parse_args()
root=a.root.resolve(); st=a.standards.resolve()
spec=importlib.util.spec_from_file_location('guard',st/'goal-css45/values-reftests.py')
guard=importlib.util.module_from_spec(spec);spec.loader.exec_module(guard)
w=guard.wpt
source=root/'wpt-css-corpus-v12'/('wpt-'+w.REVISION)
tree=root/'chromium-reference-local/wpt-official-v7/source'
inv=root/'wide-conformance-v16/css-inventory-v15.json'
blob=w.git_blobs(tree)
inventory=guard.pin(inv,blob)
prior=json.loads(a.ledger.read_bytes())
assert prior['revision']==w.REVISION and prior['denominator']==40514 and len(set(prior['verified_urls']))==prior['verified']
priorurls=set(prior['verified_urls'])
sha=lambda d:hashlib.sha256(d).hexdigest()
assert sha(a.chromium.read_bytes())==guard.CHROME_SHA
assert not a.reference_all or a.pick
famd=set(a.families)
kinds={x['path']:x['type'] for x in inventory['files']}
selected={path:meta for path,meta in blob.items() if path.split('/')[1] in famd and kinds[path]=='reftest' and any(path.startswith(prefix) for prefix in a.prefix) and re.search(a.pathname_regexp,Path(path).name)}
_,_,_,errors,index=w.load_catalog(source,selected)
assert not errors
w.css_references_network=guard.safe_css_comments
from xml.parsers import expat
# XML is admitted only under the same stock static doctype constraints used by
# goal-css53. Do not ever resolve DTDs; no internal subsets, added entity
# declarations, processing instructions, external resource requests, or scripts.
KNOWN_DTDS={
 '-//W3C//DTD XHTML 1.0 Strict//EN':'http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd',
 '-//W3C//DTD XHTML 1.0 Transitional//EN':'http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd',
 '-//W3C//DTD XHTML 1.1//EN':'http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd',
}
AHEM_PIN={
 '/fonts/ahem.css': ('b278cc14c54af7f6a2d893c6453778bceb65a8ce','5d8b9526d7be573871022125d5ec44f4893e4d851c26ab3fb6df44219422111c','text/css'),
 '/fonts/Ahem.ttf': ('4d4785a4123287a5ca08439a6230514de91df0e7','b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448','font/ttf'),
}
def ahem_bytes(route):
 oid, content_hash, mime=AHEM_PIN[route]
 body=w.verified_bytes(source/route[1:],('100644',oid))
 if sha(body)!=content_hash:raise ValueError('stock_font_pin_changed')
 return body,mime
class ClosedDocument(w.StaticHTML):
 def __init__(self):
  super().__init__()
  self.ahem=False
 def handle_starttag(self,tag,attrs):
  settings=dict(attrs)
  if a.stock_ahem and tag=='link' and len(settings)==len(attrs) and set(settings)<={'href','rel','type'} and settings.get('rel','').lower()=='stylesheet' and settings.get('href')=='/fonts/ahem.css' and settings.get('type','text/css').lower()=='text/css' and not self.ahem:
   self.ahem=True
   return
  super().handle_starttag(tag,attrs)
def closed_xhtml(raw):
 if len(raw)>w.MAX_SOURCE or b'\0' in raw:raise ValueError('xml_bounds')
 raw.decode('utf-8','strict')
 xp=expat.ParserCreate(namespace_separator='|');xp.SetParamEntityParsing(expat.XML_PARAM_ENTITY_PARSING_NEVER)
 parser=ClosedDocument()
 def deny(*_):raise ValueError('xml_external_reference_or_instruction')
 def doctype(name,system,public,subset):
  if name!='html' or subset or (system is not None and KNOWN_DTDS.get(public)!=system):
   raise ValueError('xml_nonstock_doctype')
 def decl(v,e,_):
  if v!='1.0' or (e and e.lower() not in {'utf-8','utf8'}):raise ValueError('xml_wrong_declaration')
 def name(tag):
  ns,sep,local=tag.partition('|')
  if not sep or ns!='http://www.w3.org/1999/xhtml':raise ValueError('xml_wrong_element_ns')
  return local
 def start(tag,attrs):
  clean=[]
  for k,v in attrs.items():
   if k=='http://www.w3.org/XML/1998/namespace|lang': k='lang'
   if '|' in k:raise ValueError('xml_wrong_attribute_ns')
   clean.append((k,v))
  parser.handle_starttag(name(tag),clean)
 def end(tag):parser.handle_endtag(name(tag))
 xp.XmlDeclHandler=decl;xp.StartDoctypeDeclHandler=doctype;xp.ExternalEntityRefHandler=deny
 xp.EntityDeclHandler=deny;xp.UnparsedEntityDeclHandler=deny;xp.ProcessingInstructionHandler=deny
 xp.StartElementHandler=start;xp.EndElementHandler=end;xp.CharacterDataHandler=parser.handle_data
 try:xp.Parse(raw,True)
 except expat.ExpatError as e:raise ValueError('xml_parse_failed') from e
 if parser.rejected:raise ValueError(parser.rejected)
 return parser.ahem
@lru_cache(maxsize=256)
def original(path):
 if guard.NONSTANDARD_RESOURCE.search(path) or path+'.headers' in blob:raise ValueError('custom_delivery')
 if path.endswith(('.xht','.xhtml')):mime='application/xhtml+xml'
 elif guard.FILE_FORMAT.search(path):mime='text/html'
 else:raise ValueError('unsupported_mime')
 raw=w.verified_bytes(source/path,blob[path])
 if mime=='application/xhtml+xml':ahem=closed_xhtml(raw)
 else:
  if len(raw)>w.MAX_SOURCE or b'\0' in raw:raise ValueError('html_bounds')
  parser=ClosedDocument();parser.feed(raw.decode('utf-8','strict'));parser.close()
  if parser.rejected:raise ValueError(parser.rejected)
  ahem=parser.ahem
 if ahem:
  for route in AHEM_PIN:ahem_bytes(route)
 return raw,mime,ahem
def budget(row):
 extras=row['extras']
 if not extras:return [[0,0],[0,0]]
 if set(extras)!={'fuzzy'} or row['refs'][0][1]!='==':raise ValueError('custom_metadata')
 vals=extras['fuzzy']
 if not isinstance(vals,list) or len(vals)!=1:raise ValueError('nonordinary_fuzzy')
 target, ranges=vals[0]
 if target is not None:raise ValueError('fuzzy_specific_ref')
 if len(ranges)!=2 or any(len(r)!=2 or any(type(i)!=int for i in r) or r[0]<0 or r[1]<r[0] for r in ranges) or ranges[0][1]>32 or ranges[1][1]>w.WIDTH*w.HEIGHT:
  raise ValueError('fuzzy_outside_closed_bounds')
 return ranges
pick=set(a.pick.read_text().splitlines()) if a.pick else None
rows=[]; excluded=Counter()
for r in index:
 path=r['path']
 if pick is not None and r['url'] not in pick:
  excluded['not_requested_in_exact_replay']+=1;continue
 if r['url'] in priorurls:
  excluded['already_verified']+=1;continue
 try:
  if len(r['refs'])!=1 or w.source_path(r['url'])!=path:raise ValueError('nonleaf_or_custom_reftest')
  url,op=r['refs'][0]; ref=w.source_path(url)
  if not ref or ref==path or kinds.get(ref)!='support' or op not in {'==','!='}:raise ValueError('not_closed_reference')
  fuzzy=budget(r)
  t,tm,ta=original(path); q,qm,qa=original(ref)
  rows.append(dict(url=r['url'],test=path,reference=ref,operator=op,fuzzy=fuzzy,test_mime=tm,reference_mime=qm,test_ahem=ta,reference_ahem=qa,
                   test_sha256=sha(t),reference_sha256=sha(q),test_blob=blob[path][1],reference_blob=blob[ref][1]))
 except (ValueError,UnicodeError) as e:excluded[str(e).splitlines()[0]]+=1
assert len(rows)+sum(excluded.values())==len(index)
assert len(rows)==len({r['url'] for r in rows})
if pick is not None:assert pick=={r['url'] for r in rows}
print('admitted',len(rows),'excluded',excluded,flush=True)
def relation(t,r,op,fuzz):
 import numpy as np
 t,te=t; r,re=r
 if all(lo==hi for lo,hi in te) or all(lo==hi for lo,hi in re):return {'status':'uniform'}
 d=np.abs(np.frombuffer(t,np.uint8).astype(np.int16)-np.frombuffer(r,np.uint8).astype(np.int16)).reshape((-1,3)).max(axis=1)
 hi=int(d.max()); diff=int(np.count_nonzero(d))
 a,b=fuzz
 matched=a[0]<=hi<=a[1] and b[0]<=diff<=b[1]
 return dict(status='pass' if matched==(op=='==') else 'mismatch',different_pixels=diff,max_channel_delta=hi,test_rgb_sha256=sha(t),reference_rgb_sha256=sha(r))
fonts=Path('/usr/share/fonts/truetype/noto')
profile=('--certify-static','--standards-body-flow','--font-regular',str(fonts/'NotoSans-Regular.ttf'),'--font-bold',str(fonts/'NotoSans-Bold.ttf'))
@lru_cache(maxsize=16)
def native_screenshot(exe,path):
 raw,mime,with_ahem=original(path)
 args=profile+(('--static-xhtml',) if mime=='application/xhtml+xml' else ('--recover-static-html',))
 if with_ahem:args+=('--wpt-ahem-css',str(source/'fonts/ahem.css'),'--wpt-ahem-font',str(source/'fonts/Ahem.ttf'))
 with TemporaryDirectory(prefix='outline-frontier-native-') as d:
  return w.zig_pixels(exe,Path('/usr/bin/inkscape'),raw,Path(d),'f',native_args=args)
def native(exe,row):
 try:
  pics={s:native_screenshot(exe,row[s]) for s in ('test','reference')}
  refuse={k:v for k,v in pics.items() if isinstance(v,dict)}
  if refuse:return {'status':'refused','details':refuse}
  return relation(pics['test'],pics['reference'],row['operator'],row['fuzzy'])
 except Exception as e:return dict(status='runner_error',error=type(e).__name__,diagnostic=str(e)[:96])
def scan(row):
 result=native(a.candidate.resolve(),row)
 return {**row,'native':result,'baseline':native(a.baseline.resolve(),row) if a.baseline else None,'chromium':{'status':'not_attempted'}}
with ThreadPoolExecutor(a.jobs) as pool:
 rows=list(pool.map(scan,rows))
print('native',Counter(x['native']['status'] for x in rows),flush=True)
qualifying=[r for r in rows if a.reference_all or r['native']['status']=='pass']
if qualifying and not a.native_only:
 from playwright.sync_api import sync_playwright,Error as PlaywrightError
 served={}
 policy=w.CSP
 if a.stock_ahem:policy=policy.replace("style-src 'unsafe-inline'","style-src 'self' 'unsafe-inline'; font-src 'self'")
 class Handler(BaseHTTPRequestHandler):
  def log_message(self,*_):pass
  def do_GET(self):
   selected=served.get(self.path)
   if selected is None:self.send_error(404);return
   raw,mime=selected
   self.send_response(200)
   for k,v in {'Content-Type':mime+'; charset=UTF-8','Content-Security-Policy':policy,'X-Content-Type-Options':'nosniff','Cache-Control':'no-store','Content-Length':str(len(raw))}.items():self.send_header(k,v)
   if mime=="font/ttf":self.send_header("Access-Control-Allow-Origin","*")
   self.end_headers();self.wfile.write(raw)
 server=ThreadingHTTPServer(('127.0.0.1',0),Handler);t=Thread(target=server.serve_forever,daemon=True);t.start()
 origin='http://127.0.0.1:'+str(server.server_port)
 try:
  with sync_playwright() as pw,TemporaryDirectory(prefix='color-frontier-chrome-') as d:
   b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--no-first-run','--force-device-scale-factor=1','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1'])
   try:
    for row in qualifying:
     paths={s:'/'+quote(row[s],safe='/') for s in ('test','reference')}
     served.update({url:original(row[s])[:2] for s,url in paths.items()})
     needs_ahem=any(row[s+'_ahem'] for s in ('test','reference'))
     routes=set(paths.values())
     if needs_ahem:
      for name in AHEM_PIN:served[name]=ahem_bytes(name)
      routes.update(AHEM_PIN)
     allowed={origin+url for url in routes};seen=[];denied=[]
     ctx=b.new_context(java_script_enabled=False,service_workers='block',device_scale_factor=1,viewport={'width':w.WIDTH,'height':w.HEIGHT})
     def route(x):
      q=x.request
      if q.method=='GET' and q.url in allowed:seen.append(q.url);x.continue_()
      else:denied.append(q.url);x.abort()
     ctx.route('**/*',route);pics={}
     try:
      for side,path in paths.items():
       page=ctx.new_page(); res=page.goto(origin+path,wait_until='load',timeout=10000)
       if not res or not res.ok or page.url!=origin+path or res.headers.get('content-type')!=row[side+'_mime']+'; charset=UTF-8' or res.headers.get('content-security-policy')!=policy:
        raise ValueError('exact_original_response_not_delivered')
       if page.locator('parsererror').count() or page.locator('html').count()!=1:raise ValueError('reference_parser_error')
       pic=Path(d)/(side+'.png');page.screenshot(path=pic,timeout=10000);pics[side]=w.pixels(pic);page.close()
      if denied or any(seen.count(origin+url)!=1 for url in paths.values()) or not set(seen)<=allowed:
       raise ValueError('incomplete_or_extra_requests')
      if needs_ahem and origin+'/fonts/ahem.css' not in seen:raise ValueError('required_ahem_css_not_loaded')
      row['browser_ahem_requested']=origin+'/fonts/Ahem.ttf' in seen
      row['chromium']=relation(pics['test'],pics['reference'],row['operator'],row['fuzzy'])
     except (PlaywrightError,ValueError,OSError) as e:
      row['chromium']=dict(status='runner_error',error=type(e).__name__,diagnostic=str(e)[:96])
     finally:
      ctx.close()
      for path in routes:served.pop(path,None)
   finally:b.close()
 finally:server.shutdown();server.server_close();t.join()
verified=[r['url'] for r in rows if r['native']['status']==r['chromium']['status']=='pass']
out=dict(revision=w.REVISION,inventory_sha256=sha(inv.read_bytes()),ledger_sha256=sha(a.ledger.read_bytes()),denominator=40514,candidate_sha256=sha(a.candidate.read_bytes()),baseline_sha256=sha(a.baseline.read_bytes()) if a.baseline else None,chromium_sha256=guard.CHROME_SHA,python_scope='Exact original MIME and intact source Git blobs. Script-free leaf-only. Original global fuzzy budget when present; nonuniformity required.',families=sorted(famd),prefix=a.prefix,native_profile=list(profile),font_sha256={x.name:sha(x.read_bytes()) for x in (fonts/'NotoSans-Regular.ttf',fonts/'NotoSans-Bold.ttf')},stock_ahem_pins=AHEM_PIN if a.stock_ahem else None,classified=len(index),excluded=excluded,admitted=len(rows),verified=verified,new_behavior=[r['url'] for r in rows if r['url'] in verified and r['baseline'] is not None and r['baseline']['status']!='pass'],results=rows)
a.output.write_text(json.dumps(out,sort_keys=True,indent=2)+'\n')
print('verified',len(verified),'new behavior',len(out['new_behavior']), 'chromium',Counter(r['chromium']['status'] for r in rows),flush=True)
