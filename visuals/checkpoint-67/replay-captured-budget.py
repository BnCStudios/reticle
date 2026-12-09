from hashlib import sha256,md5
from base64 import b64decode
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
import json,sys,subprocess,threading,re
base,cand,paths,cache=map(Path,sys.argv[1:5]); digest=lambda b:sha256(b).hexdigest()
table={}; seen=[]; results={}
class Replay(BaseHTTPRequestHandler):
 def log_message(self,*_):pass
 def do_GET(self):
  assert self.headers.get('Host')==f'127.0.0.1:{self.server.server_port}'
  assert not any(self.headers.get(h) for h in ('Cookie','Authorization','Origin','Referer'))
  code,h,b=table.get(self.path,(404,{},b''))
  seen.append(dict(path=self.path,status=code,accept=self.headers.get('Accept')))
  self.send_response(code)
  for k,v in h:
   self.send_header(k,v)
  self.send_header('Content-Length',str(len(b)));self.end_headers()
  try:self.wfile.write(b)
  except (BrokenPipeError,ConnectionResetError):pass
server=ThreadingHTTPServer(('127.0.0.1',0),Replay);thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start()
origin='https://example.test'; url='https://cdn.example.test/static/test.css'
css=b'div { width: 32px; height: 24px; background-color: lime; }'
ct=[('Content-Type','text/css')]; cors=[('Access-Control-Allow-Origin','*')]
route=lambda s:'/.captured-foreign-css/'+s+'.css'
def document(href,attr='crossorigin="anonymous"'):
 return f'<!doctype html><html><head><link rel="stylesheet" {attr} href="{href}"></head><body><div></div></body></html>'.encode()
def run(exe,doc,site,entries=(),assets={},loc='/',extra=(),same=()):
 table.clear();seen.clear()
 table.update(assets);table[loc]=(200,[('Content-Type','text/html')],doc)
 args=[str(exe),str(server.server_port),'--document-path',loc,'--certify-static','--standards-body-flow','--viewport','320','240',*extra]
 if site:args+=['--capture-origin',site]
 for route_path in same:args+=['--capture-sheet',route_path]
 for u,sha in entries:args+=['--capture-foreign-sheet',u,sha]
 r=subprocess.run(args,capture_output=True,timeout=12)
 if r.returncode:
  assert not r.stdout
  m=re.search(r'zig-styled-browser: ([A-Za-z0-9_]+)',r.stderr.decode())
  state=m[1] if m else 'unknown'; h=None
 else:
  frame=json.loads(r.stdout);state='green' if '#00ff00' in frame['svg'].lower() else 'frame';h=digest(r.stdout)
 return dict(state=state,requests=seen[:],stdout_sha256=h,returncode=r.returncode,stderr=r.stderr.decode())
def chk(name,state,requests,href=url,attr='crossorigin="anonymous"',body=css,headers=ct+cors,code=200,site=origin,entries=((url,digest(css)),),exe=cand):
 x=run(exe,document(href,attr),site,entries,{route(digest(css)):(code,headers,body)})
 assert (x['state'],[r['path'] for r in x['requests']])==(state,requests),(name,x)
 results[name]=x
budget='--expand-captured-css-budget'
def sha(x): return digest(x)
def large(n,color=b'lime'):
 content=b'div{width:32px;height:24px;background-color:'+color+b'}/*'
 assert len(content)+2<=n
 return content+b'x'*(n-len(content)-2)+b'*/'
def fixture(*hrefs):
 links=''.join(f'<link rel="stylesheet" href="{h}">' for h in hrefs)
 return f'<!doctype html><html><head>{links}</head><body><div></div></body></html>'.encode()
def test(name,want,bindings,listed,flags,doc=None,site=origin,requests=None):
 result=run(cand,doc or fixture(*bindings),site,assets={path:(200,ct,b) for path,b in bindings.items()},same=listed,extra=flags)
 assert result['state']==want,(name,result)
 if requests is not None: assert [l['path'] for l in result['requests']]==requests,(name,result)
 results[name]=result
try:
 a='/a.css'; b='/b.css'
 exact={a:large(700000,b'red'),b:large(1280*1024-700000)}
 test('default-one-mib-unchanged','StylesheetLimit',exact,(a,b),(),requests=['/',a,b])
 test('expanded-bound-exact-later-cascade-wins','green',exact,(a,b),(budget,),requests=['/',a,b])
 test('expanded-total-plus-one-atomic','StylesheetLimit',{a:exact[a],b:exact[b]+b' '},(a,b),(budget,),requests=['/',a,b])
 test('per-sheet-one-mib-still-atomic','StylesheetLimit',{a:large(1024*1024+1)},(a,),(budget,),requests=['/',a])
 test('per-sheet-exact-one-mib','green',{a:large(1024*1024)},(a,),(budget,),requests=['/',a])
 test('no-allowlist-expansion-refused','InvalidCaptureStylesheetIdentity',exact,(),(budget,),requests=[])
 test('no-origin-expansion-refused','InvalidCaptureOrigin',exact,(a,b),(budget,),site=None,requests=[])
 test('unlisted-css-cannot-use-expanded-budget','UnlistedCaptureStylesheet',exact,(a,),(budget,),requests=['/',a])
 test('bad-integrity-publishes-nothing','StylesheetIntegrityMismatch',exact,(a,),(budget,),doc=fixture(a).replace(b'rel=',b'integrity="sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" rel='),requests=['/',a])
 x=run(cand,fixture(a),origin,assets={a:(200,ct,exact[a])},same=(a,),extra=(budget,budget))
 assert x['returncode'] and not x['requests'],x
 results['duplicate-expansion-switch-refused']=x
 all_records=[]
 gh=(paths/'github.html').read_bytes()
 evidence={'github':{},'vercel':{}}
 github=json.loads(Path(sys.argv[5]).read_text())
 for r in github['assets'][:8]:
  body=(cache/r['url'].rpartition('/')[2]).read_bytes()
  assert len(body)==r['bytes'] and sha(body)==r['sha256']
  all_records.append((r['url'],r['sha256'],body))
 args=dict(entries=[(u,h) for u,h,_ in all_records],assets={route(h):(200,ct+cors,b) for _,h,b in all_records})
 evidence['github'].update(html_sha256=sha(gh),authorized_bytes=sum(len(b) for _,_,b in all_records),baseline=run(base,gh,'https://github.com',**args),candidate=run(cand,gh,'https://github.com',extra=(budget,),**args))
 assert evidence['github']['candidate']['state']=='StylesheetLimit'
 assert len(evidence['github']['baseline']['requests'])==8 and len(evidence['github']['candidate']['requests'])==9
 vp=Path(sys.argv[6]); locked=json.loads((vp/'round.json').read_text())
 src=next(r for r in locked['results'] if r['document_url']=='https://vercel.com/')
 vv=(paths/'vercel.html').read_bytes(); assert src['document_sha256']==sha(vv)
 vm={}
 for r in src['links']:
  file=r['path'].rpartition('/')[2]; body=(vp/file).read_bytes()
  assert len(body)==r['response_bytes'] and sha(body)==r['response_sha256'] and '200 text/css' in (vp/(file.removesuffix('.css')+'.fetch')).read_text()
  vm[r['path']]=body
 args=dict(same=tuple(vm),assets={pp:(200,[('Content-Type','text/css; charset=utf-8')],bb) for pp,bb in vm.items()})
 evidence['vercel'].update(html_sha256=sha(vv),authorized_bytes=sum(map(len,vm.values())),baseline=run(base,vv,'https://vercel.com',**args),candidate=run(cand,vv,'https://vercel.com',extra=(budget,),**args))
 assert len(evidence['vercel']['candidate']['requests'])==4 and evidence['vercel']['candidate']['state']!='StylesheetLimit',evidence['vercel']
 print(json.dumps(dict(baseline_sha256=sha(base.read_bytes()),candidate_sha256=sha(cand.read_bytes()),controls=results,original=evidence),indent=2))
finally:
 server.shutdown();server.server_close();thread.join()
