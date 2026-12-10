"""Read-only pinned test inventory. Not execution, support or expected pass counts."""
import collections,gzip,json,subprocess as sp,sys,re
from pathlib import Path
root=Path(sys.argv[1]); d=Path(__file__).resolve().parent
vm=(d/'candidate/src/vm.zig').read_text()
prior=json.loads(gzip.decompress((d/'prior.json.gz').read_bytes()))
js=set(prior['verified_paths']) | set(json.loads((d/'string-prototype-pinned-replay.json').read_text())['new_both_mode_passes'])
repo=root/'wide-test262-source'
pin=prior['revision']
def files(path):return [x for x in sp.check_output(['git','-C',str(repo),'ls-tree','-r','--name-only',pin,path],text=True).splitlines() if x.endswith('.js') and not x.endswith('_FIXTURE.js')]
def meta(path): return bool(re.search(r'(^|[-_.])(name|length|prop-desc|not-a-constructor)\.js$',path.rsplit('/',1)[1]))
def coerc(path): return bool(re.search(r'coerc|this-|return-abrupt|rangeerror|abrupt',path.rsplit('/',1)[1],re.I))
arrays={n for n in re.findall(r'(?m)^        ([a-zA-Z0-9]+),',vm.split('const ArrayMember = enum {',1)[1].split('};',1)[0])}
math=set(re.findall(r'@"Math\.([A-Za-z0-9]+)",',vm.split('const Builtin = enum {',1)[1].split('};',1)[0])) | {'sumPrecise'}
num={'toExponential','toFixed','toPrecision','toString','valueOf'}
expr={
 'Array.prototype generic reads and metadata':('test/built-ins/Array/prototype',arrays),
 'Math existing native algorithms first-class method descriptors':('test/built-ins/Math',math),
 'Number.prototype existing numeric conversion algorithms':('test/built-ins/Number/prototype',num),
 'Boolean.prototype existing brand-preserving call algorithm':('test/built-ins/Boolean/prototype',{'toString','valueOf'}),
 'String.prototype remaining families':('test/built-ins/String/prototype',None),
}
report={}
for title,(prefix,methods) in expr.items():
 all_ids=files(prefix)
 eligible=[x for x in all_ids if methods is None or x.removeprefix(prefix+'/').split('/')[0] in methods]
 remaining=[x for x in eligible if x not in js]
 metadata=[x for x in remaining if meta(x)]
 coercion=[x for x in remaining if coerc(x)]
 report[title]=dict(prefix=prefix,native_method_names=sorted(methods) if methods is not None else None,
   pinned_all_paths=len(all_ids),scoped_paths=len(eligible),already_verified=len(eligible)-len(remaining),remaining=len(remaining),
   metadata_candidates=len(metadata),coercion_candidates=len(coercion),
   metadata_by_method=dict(collections.Counter(x.removeprefix(prefix+'/').split('/')[0] for x in metadata)),
   metadata_originals=metadata,coercion_originals=coercion)
(d/'frontier.json').write_text(json.dumps(dict(pin=pin,scope='Read-only filename census; candidates are not executed or scored.',families=report),indent=2)+'\n')
for t,e in report.items():print(t,*(e[k] for k in ['scoped_paths','already_verified','remaining','metadata_candidates','coercion_candidates']))
