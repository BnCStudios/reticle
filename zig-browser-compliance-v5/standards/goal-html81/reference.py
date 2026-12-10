import argparse, hashlib, json, re
from pathlib import Path
from collections import Counter
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
for k in ('cases','wpt','chromium'):p.add_argument('--'+k,type=Path,required=True)
a=p.parse_args()
sha=lambda x:hashlib.sha256(x).hexdigest()
pinned='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert sha(a.chromium.read_bytes())==pinned
classes=json.loads(a.cases.read_text())
cases=[]
for row in classes['script_on_rows']:
 if row['class_name']!='parser_flag_without_script_tag':continue
 f,n=row['id'].split(':')
 raw=(a.wpt/f).read_bytes()
 assert hashlib.sha1(b'blob '+str(len(raw)).encode()+b'\0'+raw).hexdigest()==row['blob']
 rec=re.split(rb'(?m)^#data\r?\n',raw)[int(n)]
 body=re.split(rb'(?m)^#(?:errors|new-errors|script-on|document-fragment|document)\s*$',rec,maxsplit=1)[0][:-1]
 expected=rec.split(b'\n#document\n',1)[1].decode().strip()
 assert sha(body)==row['source_sha256']
 # Closed exact source tags only; no script execution, handlers, attributes
 # with resource URLs or external resources. Default CSP disallows frames.
 assert re.fullmatch(rb'(?:[^<]|<!--|</?(?:noscript|iframe|strong|span|p)(?: id="status")?>|<!doctype html>)*',body,re.I)
 cases.append((row['id'],body,expected))
assert len(cases)==8
control=b'<!doctype html><html><head></head><body><noscript><strong>A</strong></noscript><span>B</span></body></html>'
serializer=r"""doc => {
 const out=[];
 function run(n,ind) {
  const prefix='| '+' '.repeat(ind);
  if (n.nodeType===1) {
   out.push(prefix+'<'+n.localName+'>');
   for(const a of [...n.attributes].sort((a,b)=>a.name.localeCompare(b.name)))
     out.push(prefix+'  '+a.name+'="'+a.value+'"');
   for(const x of n.childNodes)run(x,ind+2);
  } else if (n.nodeType===3) out.push(prefix+'"'+n.nodeValue+'"');
  else if (n.nodeType===8) out.push(prefix+'<!-- '+n.nodeValue+' -->');
  else if (n.nodeType===10) out.push(prefix+'<!DOCTYPE '+n.name+'>');
  else throw Error('unexpected node '+n.nodeType);
 }
 for(const n of doc.childNodes)run(n,0);
 return out.join('\n');
}"""
results={}
route_url='https://html-case.invalid/'
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 for scripted in (True,False):
  mode='script-on' if scripted else 'script-off'
  ctx=b.new_context(offline=True,java_script_enabled=scripted,service_workers='block')
  requested=[]
  store={}
  def route(r):
   url=r.request.url;requested.append(url)
   if url not in store:return r.abort()
   return r.fulfill(status=200,body=store[url],headers={'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':"default-src 'none'; script-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'"})
  ctx.route('**/*',route)
  for i,(id,body,expected) in enumerate([('owned-control',control,None),*cases]):
   url=route_url+str(i)
   store[url]=body
   page=ctx.new_page();assert page.goto(url,wait_until='load').ok
   out=page.evaluate('('+serializer+')(document)')
   row=results.setdefault(id,{'source_sha256':sha(body)})
   row[mode]={'tree_sha256':sha(out.encode()),'matches_upstream':out==expected if expected else None}
   if id=='owned-control':
    row[mode]['tree']=out
    if scripted:
     detached=page.evaluate('source => ('+serializer+')(new DOMParser().parseFromString(source,"text/html"))',control.decode())
     row['detached-domparser']={'tree_sha256':sha(detached.encode()),'tree':detached}
   page.close()
  assert len(requested)==9 and set(requested)==set(store)
  ctx.close()
 b.close()
owned=results['owned-control'];assert owned['script-off']['tree']==owned['detached-domparser']['tree']!=owned['script-on']['tree']
for id,_,_ in cases:assert results[id]['script-on']['matches_upstream'],id
assert sum(row['script-off']['matches_upstream'] is False for row in results.values())==8
print(json.dumps(dict(pinned_chromium=pinned,revision=classes['source'],credit=False,script_on_original_matches=8,script_off_original_matches=0,active_script_rows_not_executed=6,results=results),indent=2))
