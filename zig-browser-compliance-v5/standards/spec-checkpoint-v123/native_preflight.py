import concurrent.futures, hashlib, json, pathlib, re, subprocess, sys
from collections import Counter
root,css,binary,out=map(pathlib.Path,sys.argv[1:])
fixtures=json.loads(css.read_bytes())
assert fixtures['wpt_revision']=='87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
cases=fixtures['results']; assert len(cases)==4716
roster={}
for row in cases:
 for side in ('test','reference'):
  p=row[side]; h=row[side+'_blob']; assert p.startswith('css/') and '..' not in pathlib.Path(p).parts
  assert roster.setdefault(p,h)==h
sha=lambda data:hashlib.sha256(data).hexdigest()
flags=['snapshot','--certify-static','--standards-body-flow','--viewport','800','600','--font-regular','/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf','--font-bold','/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf']
def run(item):
 p,expected=item; f=root/p; assert not f.is_symlink(); raw=f.read_bytes()
 assert hashlib.sha1(b'blob '+str(len(raw)).encode()+b'\0'+raw).hexdigest()==expected,p
 mode=['--static-xhtml'] if p.endswith(('.xht','.xhtml')) else ['--recover-static-html']
 try:q=subprocess.run([str(binary),*flags,*mode],input=raw,capture_output=True,timeout=8)
 except subprocess.TimeoutExpired:return p,{'outcome':'timeout'}
 if q.returncode==0:
  try:
   frame=json.loads(q.stdout);assert isinstance(frame['svg'],str)
  except Exception:return p,{'outcome':'invalid_success'}
  return p,{'outcome':'native_snapshot','length':len(q.stdout),'svg_sha':sha(frame['svg'].encode())}
 s=re.search(rb'zig-styled-browser: ([A-Za-z][A-Za-z0-9_]*)',q.stderr)
 return p,{'outcome':'atomic_refusal' if q.returncode==1 and not q.stdout and s else 'native_failure','exit':q.returncode,'reason':s[1].decode() if s else None}
with concurrent.futures.ThreadPoolExecutor(6) as ex: results=dict(ex.map(run,sorted(roster.items())))
pair=[]
for r in cases:
 t=results[r['test']]; f=results[r['reference']]
 if t['outcome']==f['outcome']=='native_snapshot':
  pair.append([r['url'],r['chromium']['status'],r['operator'],t['svg_sha']==f['svg_sha']])
summary={'scope':'Native preflight; valid snapshots or equal SVG are not conformance. No new pinned Chromium output or raster pairing is claimed.', 'revision':fixtures['wpt_revision'],'pairs':len(cases),'unique_inputs':len(roster),'renderer_sha256':sha(binary.read_bytes()),'outcomes':dict(Counter(row['outcome'] for row in results.values())),'both_native_snapshots':len(pair),'atomic_refusal_reasons':dict(Counter(row['reason'] for row in results.values() if row['outcome']=='atomic_refusal'))}
out.write_text(json.dumps({'summary':summary,'paired_native_snapshot_candidates':pair,'native':results},separators=(',',':'))+'\n');print(summary)
