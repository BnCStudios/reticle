import argparse,concurrent.futures,hashlib,json,re,subprocess
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
p=argparse.ArgumentParser()
for n in ('baseline','candidate','reference','wpt','git'):p.add_argument('--'+n,type=Path,required=True)
a=p.parse_args()
sha=lambda x:hashlib.sha256(x).hexdigest()
pins=json.loads(a.reference.read_bytes())
rev='87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
assert pins['revision']==rev and pins['credit'] is False
tree_dir='html/syntax/parsing/resources'
raw_ls=subprocess.check_output(['git','-C',a.git,'ls-tree',rev,tree_dir+'/'])
cases=[]
for ln in raw_ls.decode().splitlines():
 meta,path=ln.split('\t')
 if not path.endswith('.dat'): continue
 blob=meta.split()[2]; name=Path(path).name
 raw=(a.wpt/name).read_bytes()
 assert hashlib.sha1(b'blob '+str(len(raw)).encode()+b'\0'+raw).hexdigest()==blob
 for i,row in enumerate(re.split(rb'(?m)^#data\r?\n',raw)[1:],1):
  body=re.split(rb'(?m)^#(?:errors|new-errors|script-on|script-off|document-fragment|document)\s*$',row,maxsplit=1)[0]
  assert not body or body.endswith(b'\n'),(name,i,body)
  body=body[:-1]
  cmds=['snapshot','snapshot-dom','snapshot-strict']
  frag=re.search(rb'(?m)^#document-fragment\n([^\n]+)\n',row)
  if frag:
   terms=frag[1].decode().split()
   context=terms if len(terms)==2 else ['html',*terms]
   cmds+= [['snapshot-fragment',*context],['snapshot-fragment-template-contents',*context]]
  cases.append((name+f':{i:04d}',body,cmds,row))
assert len(cases)==1973,len(cases)
def cli(binary,args,data):
 if isinstance(args,str):args=[args]
 r=subprocess.run([binary,*args],input=data,capture_output=True,timeout=20)
 return [r.returncode,r.stdout,r.stderr]
def project(data):
 assert data['schema']==1
 obs=data['observation'];rows=obs['rows']; output=[]
 if obs['doctype']:
  d=obs['doctype']; assert not d['public_id'] and not d['system_id']
  output.append('| <!DOCTYPE '+d['name']+'>')
 depth=[]
 for n in rows:
  nd=0 if n['parent'] is None else depth[n['parent']]+2
  depth.append(nd)
  indent='| '+' '*nd
  if n['kind']=='element':
   assert n['namespace']=='http://www.w3.org/1999/xhtml'
   output.append(indent+'<'+n['value']+'>')
   for v in sorted(n['attributes'],key=lambda v:v['name']):
    output.append(indent+'  '+v['name']+'="'+v['value']+'"')
  elif n['kind']=='text':output.append(indent+'"'+n['value']+'"')
  elif n['kind']=='comment':output.append(indent+'<!-- '+n['value']+' -->')
  else:raise AssertionError(n)
 return '\n'.join(output)
native=[]
for id,body,cmds,row in cases:
 if id not in pins['results']:continue
 r=pins['results'][id];assert sha(body)==r['source_sha256']
 # Closed byte grammar and exact source digests from the independent pinned reference.
 assert re.fullmatch(rb'(?:[^<]|<!--|</?(?:noscript|iframe|strong|span|p)(?: id="status")?>|<!doctype html>)*',body,re.I)
 code,out,err=cli(a.candidate,'snapshot-parse-scripting-enabled',body)
 assert code==0 and not err
 diag=project(json.loads(out))
 expected=row.split(b'\n#document\n',1)[1].decode().strip()
 assert diag==expected and sha(diag.encode())==r['script-on']['tree_sha256'],(id,diag,expected)
 native.append({'id':id,'source_sha256':sha(body),'tree_sha256':sha(diag.encode()),'native_chromium_upstream':'all_match'})
assert len(native)==8
def gate(case):
 id,body,cmds,_=case
 outputs=[]
 for c in cmds:
  old=cli(a.baseline,c,body)
  new=cli(a.candidate,c,body)
  assert old==new,(id,c)
  outputs.append((c,old[0],sha(old[1]),sha(old[2])))
 return id,outputs
with concurrent.futures.ThreadPoolExecutor(12) as t: retained=list(t.map(gate,cases))
# A script body is observed as text even if it requests a DOM mutation.
danger=b'<p id=a>before</p><script>document.getElementById("a").id = "changed"</script>'
code,raw,err=cli(a.candidate,'snapshot-parse-scripting-enabled',danger)
assert code==0 and not err
rows=json.loads(raw)['observation']['rows']
assert any(any(x['name']=='id' and x['value']=='a' for x in n['attributes']) for n in rows)
assert any(n['kind']=='text' and n['value']==danger.split(b'<script>')[1].split(b'</script>')[0].decode() for n in rows)
# Owned, loopback-only destination: parsed URL attributes must remain mere text.
class NoFetchHandler(BaseHTTPRequestHandler):
 def do_GET(self):
  self.server.requests.append(self.path)
  self.send_response(404)
  self.end_headers()
 def log_message(self,*args): pass
with ThreadingHTTPServer(('127.0.0.1',0),NoFetchHandler) as srv:
 srv.requests=[]
 worker=Thread(target=srv.serve_forever,daemon=True)
 worker.start()
 u='http://127.0.0.1:'+str(srv.server_port)
 domains=f'<script src="{u}/script"></script><img src="{u}/image"><iframe src="{u}/frame"></iframe>'
 try:
  code,raw,err=cli(a.candidate,'snapshot-parse-scripting-enabled',domains.encode())
  assert code==0 and not err
  at={x['value'] for n in json.loads(raw)['observation']['rows'] for x in n['attributes'] if x['name']=='src'}
  assert at=={u+'/script',u+'/image',u+'/frame'}
 finally:
  srv.shutdown()
  worker.join(timeout=2)
 assert not srv.requests
bad=cli(a.candidate,'snapshot-parse-scripting-enabled',bytes([255]))
assert bad[0]==0 and json.loads(bad[1])=={'schema':1,'parse_error':'InvalidUtf8'} and not bad[2]
unexpected_arg=cli(a.candidate,['snapshot-parse-scripting-enabled','unused'],b'')
assert unexpected_arg[0]==1 and not unexpected_arg[1] and b'ExpectedSnapshot' in unexpected_arg[2]
print(json.dumps(dict(revision=rev,baseline_sha256=sha(a.baseline.read_bytes()),candidate_sha256=sha(a.candidate.read_bytes()),chromium_sha256=pins['pinned_chromium'],reference_sha256=sha(a.reference.read_bytes()),default_records=len(retained),byte_identical_default_invocations=sum(len(x[1]) for x in retained),default_outputs_sha256=sha(json.dumps(retained,sort_keys=True).encode()),script_body_observed_without_execution=True,resource_attributes_remained_inert_without_loopback_requests=3,invalid_utf8_or_extra_cli_arg_refusals=2,native_chromium_upstream=native),indent=2))
