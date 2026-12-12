"""Pinned official positive/negative update tests; compare unchanged prior raw modes with --retain."""
import collections,gzip,hashlib,json,os,re,subprocess,sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
ROOT,REPO,CHROME,BASE,CAND,OUT=map(lambda x:Path(x).resolve(),sys.argv[1:7])
RETAIN='--retain' in sys.argv[7:]
BRIDGE='--bridge' in sys.argv[7:]
DIR=Path(__file__).resolve().parent
PIN='169bb1606b2fa39589677883e833eb5ebf210cd9'
sha=lambda data:hashlib.sha256(data).hexdigest()
git=['git','-C',str(REPO)]
environment={**os.environ,'GIT_NO_LAZY_FETCH':'1'}
def g(*a):return subprocess.check_output([*git,*a],env=environment)
def dump(p,data):p.write_bytes(gzip.compress((json.dumps(data,indent=2)+'\n').encode(),mtime=0))
def read(p):return json.loads(p.read_text())
def ungz(p):return json.loads(gzip.decompress(p.read_bytes()))
P=ROOT/'zig-browser-compliance-v5/standards'
names=['native-js-date-utc','native-js-date-iso','native-js-iterator-class','native-js-class-static-reference']
utc,iso,itr,static=(P/n for n in names)
latest=read(static/'receipt.json')
assert sha((ROOT/'zig-browser-js-core-v4/src/vm.zig').read_bytes())==latest['candidate_vm_sha256']=='2dae549fb3655f18ce6ea3dbe7e4ce21cfe961205be1feaf1b11d424bbc118c3'
assert latest['test262_source_commit']==PIN
assert sha(CHROME.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
stock={k:g('show',PIN+':harness/'+k) for k in ('sta.js','assert.js','propertyHelper.js','compareArray.js','isConstructor.js')}
assert sha(stock['isConstructor.js'])=='68e1a3e4565a8d33ea7fc918627fbbf446bcf14d7a939777616b2b545a5e7d32'
ids=gzip.decompress((utc/'retained-originals.txt.gz').read_bytes()).decode().splitlines()
ids+=(utc/'date-utc-new-behavior.txt').read_text().splitlines()
ids+=(iso/'iso-new-behavior.txt').read_text().splitlines()
fresh_ids=set((itr/'iterator-class-existing-capability.txt').read_text().splitlines()+
              (itr/'iterator-class-new-behavior.txt').read_text().splitlines()+
              (static/'static-class-new-behavior.txt').read_text().splitlines())
ids+=sorted(fresh_ids); assert len(ids)==len(set(ids))==12156 and len(fresh_ids)==197
base_hash=sha(BASE.read_bytes())
cand_hash=sha(CAND.read_bytes())
if not BRIDGE:
 bridge=ungz(OUT.parent/'update-baseline-bridge.json.gz')
 assert bridge['baseline_sha256']==base_hash and bridge['candidate_sha256']==cand_hash
 assert bridge['published_modes']==782 and bridge['superseded_changes']==174 and not bridge['changes']
mapping={}
for row in g('ls-tree','-r','-z',PIN,'test').split(b'\0'):
 if row:
  header,relative=row.split(b'\t',1)
  mapping[relative.decode()]=header.split()[-1]
def metadata(body,field):
 header=body.split(b'/*---',1)[1].split(b'---*/',1)[0]
 hit=re.search(rb'(?m)^'+field+rb':\s*\[([^\]]*)\]',header)
 return [x.strip() for x in hit[1].decode().split(',') if x.strip()] if hit else []
def raw_bytes(proc, ident):
 oid=mapping[ident]
 proc.stdin.write(oid+b'\n');proc.stdin.flush()
 info=proc.stdout.readline().split()
 assert info[:2]==[oid,b'blob'],info
 body=proc.stdout.read(int(info[2]))
 assert proc.stdout.read(1)==b'\n'
 return body
def pass_native(v):
 return v is not None and v['error_name'] is None and not v['assertion_failed'] and v['assertions']>0
def run(binary,code,helpers):
 args=[binary,'--phase-json']+(['--property-helper'] if 'propertyHelper.js' in helpers else [])
 try:
  r=subprocess.run(args,input=code,capture_output=True,timeout=20)
  if r.returncode or r.stderr or not r.stdout:return None,None
  return json.loads(r.stdout),sha(r.stdout)
 except (TimeoutError,subprocess.TimeoutExpired):return None,None
def native_src(body,mode,helpers,extra_lf):
 prefix=b'"use strict";\n' if mode=='strict' else b''
 support=b''.join(stock[x]+b'\n' for x in helpers if x not in ('compareArray.js','propertyHelper.js'))
 return prefix+support+body+(b'\n' if extra_lf else b'')
if BRIDGE:
 older=[r for path in [itr/'iterator-original-modes.json.gz',itr/'class-original-modes.json.gz'] for r in ungz(path)['rows']]
 newer=ungz(static/'exact-original-modes.json.gz')['rows']
 key=lambda r:(r['path'],r['mode'])
 old_map={key(r):r for r in older}; new_map={key(r):r for r in newer}
 overlap=set(old_map)&set(new_map)
 assert (len(old_map),len(new_map),len(overlap))==(774,234,226)
 assert all(old_map[k]['sha256']==new_map[k]['raw'] and old_map[k]['includes']==new_map[k]['includes'] for k in overlap)
 revised=[k for k in sorted(overlap) if old_map[k]['candidate_sha']!=new_map[k]['candidate_sha']]
 new_credits=set(ungz(static/'exact-original-modes.json.gz')['newly_passing'])
 assert len(revised)==174 and {k[0] for k in revised}.issubset(new_credits)
 published=list((old_map|new_map).values())
 assert len(published)==782
 def bridge_jobs():
  with subprocess.Popen([*git,'cat-file','--batch'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,env=environment) as cat:
   for row in published:
    raw=raw_bytes(cat,row['path']); assert sha(raw)==row.get('sha256',row.get('raw'))
    yield row,raw
   cat.stdin.close()
 def replay(t):
  row,raw=t
  a,h=run(BASE,native_src(raw,row['mode'],row['includes'],True),row['includes'])
  return row, h, row['candidate_sha']
 changes=[]
 with ThreadPoolExecutor(max_workers=2) as pool:
  for row,h,expect in pool.map(replay,bridge_jobs()):
   if h is None or h!=expect: changes.append(dict(path=row['path'],mode=row['mode'],expected=expect,actual=h))
 dump(OUT,dict(pin=PIN,baseline_sha256=base_hash,candidate_sha256=cand_hash,published_modes=len(published),older_matrix_modes=774,newer_matrix_modes=234,overlap_modes=226,superseded_changes=len(revised),changes=changes,
                 static_receipt_sha256=sha((static/'receipt.json').read_bytes()),static_vm_sha256=latest['candidate_vm_sha256']))
 assert not changes,changes[:5]
 print('782 unique latest published raw modes byte-identical; 174 prior observations explicitly superseded by Wave400 actual original gains.')
 raise SystemExit(0)
if RETAIN:
 selected=sorted(ids)
 negative=set()
else:
 positively=(DIR/'positive-uncredited.txt').read_text().splitlines()
 negative=set((DIR/'negative-controls-uncredited.txt').read_text().splitlines())
 assert len(positively)==70 and len(negative)==34
 assert sha(('\n'.join(positively)+'\n').encode())=='57a2e4d87c252a9d78846d90ea5ed2b24c5c6a766518b57cfe334e630baa2dc9'
 assert sha(('\n'.join(sorted(negative))+'\n').encode())=='b691856fa184a0a990a69092ed438707fa4a2e9dd2a26afda1483da0fc74ec83'
 selected=sorted(positively+list(negative));assert not set(selected).intersection(ids)
def jobs():
 with subprocess.Popen([*git,'cat-file','--batch'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,env=environment) as cat:
  for ident in selected:
   body=raw_bytes(cat,ident)
   helpers=metadata(body,b'includes')
   flags=metadata(body,b'flags')
   if RETAIN and ident not in fresh_ids:
    helpers=['propertyHelper.js'] if 'propertyHelper.js' in helpers else []
   assert not set(helpers)-set(stock)
   ms=('sloppy',) if ('noStrict' in flags or 'raw' in flags) else ('strict',) if 'onlyStrict' in flags else ('sloppy','strict')
   if ident in negative:
    header=body.split(b'---*/',1)[0]
    assert re.search(rb'(?m)^\s+phase: parse$',header) and re.search(rb'(?m)^\s+type: SyntaxError$',header)
   for m in ms:
    row=dict(path=ident,oid=mapping[ident].decode(),source_sha256=sha(body),mode=m,helpers=helpers,negative=ident in negative)
    yield row,body
  cat.stdin.close()
def pair(t):
 row,body=t
 payload=native_src(body,row['mode'],row['helpers'],not RETAIN or row['path'] in fresh_ids)
 old,b=run(BASE,payload,row['helpers']); new,c=run(CAND,payload,row['helpers'])
 row.update(baseline=old,baseline_stdout=b,candidate=new,candidate_stdout=c)
 return row,body
allrows=[];dif=[];latest_count=0
with ThreadPoolExecutor(max_workers=2) as ex:
 for i,(row,body) in enumerate(ex.map(pair,jobs()),1):
  if RETAIN:
   current=row['path'] in fresh_ids
   latest_count+=current
   if row['baseline_stdout'] is None or row['candidate_stdout'] is None or row['baseline_stdout']!=row['candidate_stdout'] or (current and not(pass_native(row['baseline']) and pass_native(row['candidate']))):
    dif.append(row)
   if i%1000==0:print(i,'raw modes checked',flush=True)
  else: allrows.append((row,body))
proof=dict(pin=PIN,prior_count=len(ids),baseline_sha256=base_hash,candidate_sha256=cand_hash,chromium_sha256=sha(CHROME.read_bytes()),
           selected=len(selected),modes=i,native_helpers={h:sha(v) for h,v in stock.items()})
if RETAIN:
 proof.update(latest_exact_stock_modes=latest_count,raw_changes=len(dif),differences=dif)
 dump(OUT,proof)
 assert (i,latest_count,len(dif))==(24063,394,0),(i,latest_count,len(dif),dif[:2])
 print('12,156 retained /24,063 raw required modes unchanged, incl 394 exact latest stock-helper modes')
 raise SystemExit(0)
from playwright.sync_api import sync_playwright
js='''([helpers,body])=>{const f=document.createElement('iframe');document.body.append(f);try{for(const h of helpers)f.contentWindow.eval(h);f.contentWindow.eval(body);return 'pass'}catch(e){return e?.name??'throw'}finally{f.remove()}}'''
grouper=collections.defaultdict(list)
with sync_playwright() as w:
 browser=w.chromium.launch(executable_path=str(CHROME),headless=True,chromium_sandbox=True)
 assert browser.new_browser_cdp_session().send('Browser.getVersion')['revision']=='@03768130ff041b65ae5b9ec12e4f1902756ffb44'
 ctx=browser.new_context(offline=True,service_workers='block')
 cdp=ctx.new_cdp_session(ctx.new_page())
 for row,body in allrows:
  src=(b'"use strict";\n' if row['mode']=='strict' else b'')+body
  helpers=[stock[k].decode() for k in ['sta.js','assert.js']+row['helpers']]
  c=cdp.send('Runtime.evaluate',dict(expression='('+js+')('+json.dumps([helpers,src.decode()])+')',timeout=3000,returnByValue=True))
  row['chromium']=c.get('result',{}).get('value','browser failure')
  grouper[row['path']].append(row)
 ctx.close(); browser.close()
assert len(grouper)==104 and i==170
def good(row,status):
 obj=row[status]
 if row['negative']:
  return row['chromium']=='SyntaxError' and obj is not None and obj['phase']=='parse' and obj['error_name']=='InvalidSyntax' and not obj['assertion_failed'] and obj['assertions']==0
 return row['chromium']=='pass' and pass_native(obj)
def passed(paths,status):return {p for p in paths if all(good(x,status) for x in grouper[p])}
normal=set(selected)-negative; prior=passed(normal,'baseline'); candidate=passed(normal,'candidate')
neg_prior=passed(negative,'baseline'); neg_current=passed(negative,'candidate')
proof.update(positive_new=sorted(candidate-prior),positive_existing=sorted(candidate&prior),positive_lost=sorted(prior-candidate),
             parse_negative_exact=sorted(neg_current),parse_negative_preexisting=sorted(neg_prior),
             parse_negative_newly_exact=sorted(neg_current-neg_prior),parse_negative_vm_refused=list(sorted(negative-neg_current)),
             parse_negative_lost=list(sorted(neg_prior-neg_current)),rows=[r for r,_ in allrows])
dump(OUT,proof)
print(json.dumps({k:len(v) if isinstance(v,list) else v for k,v in proof.items() if k!='rows'}))
