"""Read-only test inventory, before any native or Chromium scoring."""
from pathlib import Path
import subprocess as sp,gzip,json,sys,re,collections,os,hashlib
root=Path(sys.argv[1]); repo=root/'wide-test262-source'; pin='169bb1606b2fa39589677883e833eb5ebf210cd9'
prior=set(json.loads(gzip.decompress(Path('prior.json.gz').read_bytes()))['verified_paths'])
vm=Path('candidate/src/vm.zig').read_text()
builtin=vm.split('const StaticBuiltin = enum {',1)[1].split('    fn name(',1)[0]
scopes={'test/built-ins/'+n.replace('.','/') for n in re.findall(r'@"([A-Za-z]+\.[A-Za-z][A-Za-z0-9]+)"',builtin)}
scopes|={'test/built-ins/'+x for x in ('parseInt','parseFloat','isNaN','isFinite')}
scopes|={'test/built-ins/Object/prototype/'+n for n in ('hasOwnProperty','propertyIsEnumerable','isPrototypeOf','toString','valueOf')}
scopes|={'test/built-ins/Array/prototype/'+n for n in ('push','pop','shift','unshift','reverse','fill','copyWithin','splice','sort')}
g=['git','-C',str(repo)]; env={**os.environ,'GIT_NO_LAZY_FETCH':'1'}
tp={}
raw=sp.check_output([*g,'ls-tree','-r','-z',pin,*sorted(scopes)],env=env)
for row in raw.split(b'\x00'):
 if row:
  head,_,path=row.partition(b'\t'); tp[path.decode()]=head.split()[-1]
counts=collections.Counter()
with sp.Popen([*g,'cat-file','--batch'],stdin=sp.PIPE,stdout=sp.PIPE,env=env) as p:
 for f,oid in tp.items():
  if f in prior or not f.endswith('.js') or f.endswith('_FIXTURE.js'): continue
  p.stdin.write(oid+b'\n');p.stdin.flush()
  i,ty,n=p.stdout.readline().split()
  assert i==oid and ty==b'blob'
  raw=p.stdout.read(int(n));assert p.stdout.read(1)==b'\n'
  assert hashlib.sha1(b'blob '+n+b'\x00'+raw).hexdigest().encode()==oid
  text=raw.decode('utf-8')
  if '---*/' not in text:continue
  meta,code=text.split('---*/',1)
  if re.search(r'(?m)^(?:negative|locale|flags):',meta): continue
  feature=re.search(r'(?m)^features: \[([^\]]+)\]',meta)
  if feature and any(k in feature[1].lower() for k in ('symbol','intl','regexp','async','proxy','generator','arraybuffer','function-bind','iterator','resizable','sharedarraybuffer','stress')):continue
  inc=re.search(r'(?m)^includes: \[([^\]]+)\]',meta)
  if inc and not set(inc[1].split(', '))<={'propertyHelper.js','isConstructor.js','compareArray.js'}: continue
  code=re.sub(r'(?m)//.*$','',code)
  clean=re.sub(r"\bnew\s+Function\s*\(\s*\)", "", code)
  if re.search(r'\b(eval|Function|Proxy|fetch|Worker|RegExp|XMLHttpRequest|document|window|import|Intl|WebAssembly|SharedArrayBuffer)\b',clean): continue
  if re.search(r'(?<![0-9a-zA-Z ])/(?![*/])[^/\n]+/[gimysu]*',code):continue
  if any(x in f.lower() for x in ('stress','exploit','crash','giant','oom','memory-corruption')):continue
  if text.count('\n')>110 or not re.search(r'\b(assert\s*\(|assert\.|compareArray\s*\(|verify(?:Property|PrimordialCallableProperty)\s*\(|throw\s+new\s+Test262Error\b)',code):continue
  counts[f.split('/')[2]]+=1
  print(f+'\t'+' '.join(code.split()))
 p.stdin.close(); assert p.wait()==0
print(f'Baseline-scope paths: {len(tp)}. Uncredited admitted native pilot: {sum(counts.values())}.',file=sys.stderr)
print(counts,file=sys.stderr)
