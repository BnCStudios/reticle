"""Inventory candidate audited built-in families, not a score or browser run."""
from pathlib import Path
import subprocess as sp,gzip,json,sys,re,collections
root=Path(sys.argv[1]); repo=root/'wide-test262-source'; pin='169bb1606b2fa39589677883e833eb5ebf210cd9'
prior=set(json.loads(gzip.decompress(Path('prior.json.gz').read_bytes()))['verified_paths'])
vm=Path('baseline/src/vm.zig').read_text()
arrays=set(re.findall(r'(?m)^        ([A-Za-z0-9]+),',vm.split('const ArrayMember = enum {',1)[1].split('};',1)[0]))
math=set(re.findall(r'@"Math\.([A-Za-z0-9]+)",',vm.split('const Builtin = enum {',1)[1].split('};',1)[0]))|{'sumPrecise','random'}
families={
 'Math':math,
 'Array/prototype':arrays,
 'Number/prototype':{'toString','valueOf','toFixed','toExponential','toPrecision'},
 'Boolean/prototype':{'toString','valueOf'},
}
def git(*a):return sp.check_output(['git','-C',str(repo),*a]).decode()
new=set()
for family,methods in families.items():
 prefix='test/built-ins/'+family
 all_paths=git('ls-tree','-r','--name-only',pin,prefix).splitlines()
 scopes=[f for f in all_paths if f.removeprefix(prefix+'/').split('/')[0] in methods or family=='Math' and re.fullmatch(r'[A-Z0-9_]+|prop-desc\.js|proto\.js',f.removeprefix(prefix+'/').split('/')[0])]
 available=[]
 for f in scopes:
  if f in prior or not f.endswith('.js') or f.endswith('_FIXTURE.js'):continue
  raw=git('show',pin+':'+f)
  meta,code=raw.split('---*/',1)
  if re.search(r'(?m)^(?:negative|locale|flags):',meta):continue
  feature=re.search(r'(?m)^features: \[([^\]]+)\]',meta)
  if feature and any(k in feature[1].lower() for k in ('symbol','intl','regexp','async','proxy','generator','arraybuffer','function-bind','iterator','resizable')):continue
  inc=re.search(r'(?m)^includes: \[([^\]]+)\]',meta)
  if inc and not set(inc[1].split(', '))<={'propertyHelper.js','isConstructor.js','compareArray.js'}:continue
  code=re.sub(r'(?m)//.*$','',code)
  clean=re.sub(r"\bnew\s+Function\s*\(\s*\)", "", code)
  if re.search(r'\b(eval|Function|Proxy|fetch|Worker|RegExp|XMLHttpRequest|document|window|import|Intl|WebAssembly)\b',clean):continue
  if re.search(r'(?<![0-9a-zA-Z ])/(?![*/])[^/\n]+/[gimysu]*',code):continue
  if raw.count('\n')>110 or not re.search(r'\b(assert\s*\(|assert\.|compareArray\s*\(|verify(?:Property|PrimordialCallableProperty)\s*\(|throw\s+new\s+Test262Error\b)',code):continue
  available.append(f)
  print(f+'\t'+' '.join(code.split()))
 print(f'{family}: {len(all_paths)} tree paths, {len(scopes)} current-method/Math-root, {len(available)} uncredited admitted pilot',file=sys.stderr)
