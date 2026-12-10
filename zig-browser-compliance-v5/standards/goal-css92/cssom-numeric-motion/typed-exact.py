"""Exact unchanged original CSS Typed OM fixtures, native typed-object differential."""
from pathlib import Path
from importlib.util import spec_from_file_location,module_from_spec
from concurrent.futures import ThreadPoolExecutor
import argparse,hashlib,gzip,json,re,subprocess,sys,collections
p=argparse.ArgumentParser(description=__doc__)
for k in ('standards','native','chromium','ledger','output'):p.add_argument('--'+k,type=Path,required=True)
a=p.parse_args()
q=spec_from_file_location('exact',a.standards/'goal-css47/cssom-exact.py');s=module_from_spec(q);q.loader.exec_module(s)
sha=lambda b:hashlib.sha256(b).hexdigest()
assert sha(a.chromium.read_bytes())==s.CHROME
root='/css/css-typed-om/'
numeric='stylevalue-subclasses/numeric-objects/'
helper=root+'resources/testhelper.js'
s.HELPERS={k:v for k,v in s.HELPERS.items() if k.startswith('/resources/')} | {helper:'ae61879fddfa49de9067d469c7168ebd1b8ffe74'}
cases={}
def fixture(path,oid,uses_helper=True):
 row={'id':root+path,'path':(root+path)[1:],'blob':oid,'helpers':list(s.HELPERS) if uses_helper else [k for k in s.HELPERS if k!=helper],'calls':[]}
 cases[row['id']]=row
 return row['calls']
def call(name,*checks):
 return {'name':name,'checks':[{'request':req,'expected':expected} for req,expected in checks]}
def unit(name,n=1,factory=False,**rest):
 return dict(mode='factory' if factory else 'unit',unit=name,value=n,**rest)
def typed(name,n=1,**rest):
 return {'op':'unit','unit':name.lower(),'value':n,'fault':None,**rest}
def primitive(name,n=1,factory=False):
 return dict(op='unit',unit=name,value=n,from_factory=factory)
def node(op,*args,arithmetic=False): return dict(op=op,args=args,arithmetic=arithmetic)
def math(*nodes,target=None,equals=()):
 return dict(mode='math',entries=nodes,target=target,equals=equals)
def type_is(*powers):
 return dict(powers=list(powers)+[0]*(7-len(powers)),fault=None)
ledger=json.loads(a.ledger.read_bytes())
assert ledger['denominator']==40514 and ledger['revision']==s.REVISION and ledger['verified']==len(set(ledger['verified_urls']))
helper_raw=s.helpers()[helper]
unit_text=helper_raw.decode().split('const gValidUnits = [',1)[1].split('];',1)[0]
valid_units=re.findall("'([A-Za-z-]+)'",unit_text);assert len(valid_units)==34
c=fixture(numeric+'cssUnitValue.html','b44c67129fc465a590f76bdf7d3dba55383e76bf')
c.append(call('Constructing CSSUnitValue with an unknown unit throws a TypeError',(unit('lemon',0),{'fault':'TypeError'})))
c.append(call('Constructing CSSUnitValue with a empty string unit throws a TypeError',(unit('',0),{'fault':'TypeError'})))
for name in valid_units:c.append(call('CSSUnitValue can be constructed with '+name,(unit(name,-3.14),typed(name,-3.14))))
c=fixture(numeric+'cssUnitValue-value.html','4dff735e971367e9624a6c1029f747a9ce1eb520',False)
c.append(call('CSSUnitValue.value can be updated to a different value',(unit('px',-3.14,assign=3.14),typed('px',3.14))))
c=fixture(numeric+'numeric-factory.tentative.html','51b282b6ea26805a619db1ca4f4b11a391fdd36b')
for name in valid_units:c.append(call(f'CSS.{name} returns a CSSUnitValue with correct value and unit',(unit(name,12.3,True),typed(name,12.3))))
c=fixture('stylevalue-serialization/cssUnitValue.tentative.html','fc798ddbbfa9e4303565979a387b7865ed8f66d6')
for n,want,title in [('px','3.14px','length unit'),('percent','3.14%','unit "percent"'),('number','3.14','unit "number"')]:
 c.append(call(f'CSSUnitValue with {title} constructed from IDL serializes correctly',(unit(n,3.14),typed(n,3.14,serialized=want)),(unit(n,3.14,True),typed(n,3.14,serialized=want))))
c.append(call('CSSUnitValue with integer values constructed from IDL serializes correctly',(unit('number',3),typed('number',3,serialized='3'))))
c.append(call('CSSKeywordValue from DOMString modified by "value" setter serializes correctly',(dict(mode='property',property='width',source='1px',assign=3.14),typed('px',3.14,serialized='3.14px'))))
c.append(call('CSSKeywordValue from CSSOM modified by "value" setter serializes correctly',(dict(mode='declaration',property='width',source='width: 1px',assign=3.14),typed('px',3.14,serialized='3.14px'))))
c=fixture('container-length-units-type.html','96aa4e2012a9e91f2fb747aba3d3e0329795635e',False)
for name in ['cqw','cqh','cqi','cqb','cqmin','cqmax']:
 c.append(call(f'CSS.{name}() has length type',(unit(name,1,True),typed(name,1)|type_is(1))))
 c.append(call(f'new CSSUnitValue(1, "{name}") has length type',(unit(name),type_is(1))))
 c.append(call(f'{name} can be added to px',(math(primitive(name,factory=True),primitive('px',factory=True),node('sum',0,1,arithmetic=True)),type_is(1)|{'op':'sum'})))
 c.append(call(f'{name} cannot be added to a number',(math(primitive(name,factory=True),primitive('number',factory=True),node('sum',0,1,arithmetic=True)),{'fault':'TypeError'})))
 c.append(call(f'{name} multiplied by {name} has length^2 type',(math(primitive(name,factory=True),primitive(name,factory=True),node('product',0,1,arithmetic=True)),type_is(2))))
c=fixture(numeric+'equals.tentative.html','dc1e7959f6e32175797c784b57cb5560841ea9f8')
for name,l,r,expected in [
 ('Two CSSUnitValues with same value and unit are equal',primitive('px',1,True),primitive('px',1,True),True),
 ('Two CSSUnitValues with different values are not equal',primitive('px',0,True),primitive('px',1,True),False),
 ('Two CSSUnitValues with different units are not equal',primitive('px',1,True),primitive('number',1,True),False),
]:
 c.append(call(name,(math(l,r,target=0,equals=(1,)),dict(fault=None,equal=expected))))
z,o=primitive('number',0),primitive('number',1)
pair={
 'different types are not equal':([z,node('negate',0),node('sum',0,1),node('product',0,1)],2,[3],False),
 'different number of values are not equal':([z,node('negate',0),node('sum',0,1),node('sum',0)],2,[3],False),
 'different values are not equal':([z,o,node('negate',0),node('negate',1),node('sum',0,2),node('sum',0,3)],4,[5],False),
 'same structure are equal':([z,node('negate',0),node('sum',0,1),node('negate',0),node('sum',0,3)],2,[4],True),
}
for desc,(tree,target,other,eq) in pair.items():
 c.append(call('Two CSSMathValues with '+desc,(math(*tree,target=target,equals=other),dict(fault=None,equal=eq))))
tree=[z,o,node('negate',0),node('negate',1),node('sum',0,2),node('sum',0,2),node('sum',0,2),node('sum',0,2),node('sum',0,3)]
c.append(call('Multiple CSSMathValues with same structure are equal',(math(*tree,target=4,equals=(5,6,7)),dict(fault=None,equal=True))))
c.append(call('Multiple CSSMathValues with one different are not equal',(math(*tree,target=4,equals=(5,8,7)),dict(fault=None,equal=False))))
tree=[primitive('number',i) for i in (1,2,3)]+[primitive('number',i,True) for i in (1,2,3)]+[primitive('px',i,True) for i in (1,2,3)]+[node('clamp',0,1,2),node('clamp',3,4,5),node('clamp',6,7,8)]
c.append(call('Two CSSMathClamp with same value and unit are equal',(math(*tree,target=9,equals=(10,)),dict(fault=None,equal=True))))
c.append(call('Two CSSMathClamp with different units are not equal',(math(*tree,target=9,equals=(11,)),dict(fault=None,equal=False))))
window_cases={}
def window_fixture(file,oid,title):
    path=root+numeric+file
    ident=path.removesuffix('.js')+'.html'
    row=dict(id=ident,path=path[1:],blob=oid,title=title,helpers=[*s.HELPERS,path],calls=[])
    window_cases[ident]=row
    return row['calls']
def axis_index(**items):
    keys=['length','angle','time','frequency','resolution','flex','percent']
    return dict(fault=None,powers=[items.get(k,0) for k in keys],percent_hint=items.get('hint'))
c=window_fixture('create-a-type.tentative.any.js','de799c3e541bb130855cf6ea5004deef594e6a51','Creating Type From A Unit')
c.append(call('Creating a type from "number" returns {}',(unit('number',0),axis_index())))
c.append(call('Creating a type from "percent" returns { percent: 1 }',(unit('percent',0),axis_index(percent=1))))
for n,k in [('px','length'),('deg','angle'),('s','time'),('Hz','frequency'),('dpi','resolution'),('fr','flex')]:
 c.append(call(f'Creating a type from <{k}> returns {{ {k}: 1 }}',(unit(n,0),axis_index(**{k:1}))))
c=window_fixture('cssMathNegate-type.any.js','5c55dba05144c59fea7d7c10e3144e19b19f0446','CSSMathNegate.type')
c.append(call('Negating a type with empty map returns the empty map',(math(z,node('negate',0)),axis_index())))
c.append(call('Negating a type returns the same type',(math(primitive('px',0),node('negate',0)),axis_index(length=1))))
c=window_fixture('cssMathInvert-type.any.js','d50b76688500921d99f619b7c9efc2286e8d4cd1','CSSMathInvert.type')
px,seconds,pct=primitive('px',0),primitive('s',0),primitive('percent',0)
c.append(call('Inverting a type with empty map returns the empty map',(math(z,node('invert',0)),axis_index())))
c.append(call('Inverting a type negates all its exponents',(math(px,seconds,node('product',0,1),node('invert',2)),axis_index(length=-1,time=-1))))
c.append(call('Inverting an inverted type returns the original type',(math(px,node('invert',0),node('invert',1)),axis_index(length=1))))
c=window_fixture('cssnumericvalue-multiply-two-types.tentative.any.js','710db1e90f4c095cc8ab3bb5152413ca46795124','Multiplying Two Numeric Types')
c.append(call('Multiplying two types with different non-null percent hints throws TypeError',(math(px,seconds,pct,node('sum',0,2),node('sum',1,2),node('product',3,4)),dict(fault='TypeError'))))
c.append(call('Multiplying two types with same base types adds exponents',(math(px,px,node('product',0,1)),axis_index(length=2))))
c.append(call('Multiplying two types with different base types adds exponents',(math(px,seconds,node('product',0,1)),axis_index(length=1,time=1))))
c.append(call('Multiplying two types respects the sign of the exponents',(math(px,seconds,node('invert',1),node('product',0,2)),axis_index(length=1,time=-1))))
c.append(call('Multiplying a type with no exponents is a no-op',(math(px,z,node('product',0,1)),axis_index(length=1))))
c.append(call('Multiplying a type with percent hint applies the percent hint',(math(px,pct,node('sum',0,1),node('product',2,0)),axis_index(length=2,hint='length'))))
c.append(call('Multiplying two types with same percent hint applies the percent hint',(math(px,pct,node('sum',0,1),node('sum',0,1),node('product',2,3)),axis_index(length=2,hint='length'))))
c=window_fixture('add-two-types.tentative.any.js','a41faf0699afb2a3a7ad330c864bf517b34e1049','Adding Two Numeric Types')
for op in ['sum','min','max','clamp']:
 def construct(i,j):return node(op,i,j,j) if op=='clamp' else node(op,i,j)
 cls='CSSMath'+op.capitalize()
 choices=[
  ('Adding two non-addable types in the '+cls+' constructor throws TypeError',math(z,px,construct(0,1)),dict(fault='TypeError')),
  ('Adding two types with the same base type in the '+cls+' constructor returns the same type',math(px,px,construct(0,1)),axis_index(length=1)),
  ('Adding two types with empty maps in the '+cls+' constructor returns an empty map',math(z,z,construct(0,1)),axis_index()),
  ('Adding a type containing percent in the '+cls+' constructor returns a type with a percent hint',math(px,pct,construct(0,1)),axis_index(length=1,hint='length')),
  ('Adding a squared length type and a percent type in the '+cls+' constructor throws TypeError',math(px,pct,node('product',0,0),construct(2,1)),dict(fault='TypeError')),
  ('Adding a type with a percent hint in the '+cls+' constructor returns a type with the same percent hint',math(px,pct,node('sum',0,1),construct(2,0)),axis_index(length=1,hint='length')),
  ('Adding two types with the same percent hint in the '+cls+' constructor returns a type with that percent hint',math(px,pct,node('sum',0,1),node('sum',0,1),construct(2,3)),axis_index(length=1,hint='length')),
 ]
 c.extend(call(name,(query,expected)) for name,query,expected in choices)
records=s.git_blobs(s.TREE);s.seal(s.INV,records)
sys.path.insert(0,str(s.SOURCE/'tools'))
import localpaths
from manifest.sourcefile import SourceFile
by_path={x['path']:x['type'] for x in json.loads(s.INV.read_bytes())['files']}
for r in cases.values():
 assert r['id'] not in ledger['verified_urls']
 assert by_path[r['path']]=='testharness'
 assert records[r['path']]==('100644',r['blob'])
 raw=s.verified_bytes(s.SOURCE/r['path'],records[r['path']])
 kind,variants=SourceFile(str(s.SOURCE),r['path'],'/',hash=r['blob'],contents=raw).manifest_items()
 assert kind=='testharness' and [v.url for v in variants]==[r['id']]
 r['sha256']=sha(raw)
# WPT's actual pinned AnyHtmlHandler wrapper is used for the declared
# window variant. Worker globals are not synthesized or credited.
wrapper_path='tools/serve/serve.py'
wrapper_record=('100644','a96b65de9dbbc3462853335a4a5cea471ccad50d')
assert subprocess.check_output(['git','-C',str(s.TREE),'ls-tree',s.REVISION,'--',wrapper_path],text=True).split('	',1)[0].split()==[wrapper_record[0],'blob',wrapper_record[1]]
wrapper_raw=s.verified_bytes(s.SOURCE/wrapper_path,wrapper_record)
template=re.search(r'class AnyHtmlHandler\(HtmlWrapperHandler\):[\s\S]*?wrapper = """([\s\S]*?)"""',wrapper_raw.decode()).group(1)
window_sources={}
extras={}
for r in window_cases.values():
 assert r['id'] not in ledger['verified_urls']
 assert by_path[r['path']]=='testharness' and records[r['path']]==('100644',r['blob'])
 raw=s.verified_bytes(s.SOURCE/r['path'],records[r['path']])
 kind,variants=SourceFile(str(s.SOURCE),r['path'],'/',hash=r['blob'],contents=raw).manifest_items()
 assert kind=='testharness' and r['id'] in [v.url for v in variants]
 meta=dict(re.findall(r'^// META: (\w+)=(.+)$',raw.decode(),re.M))
 assert meta['title']==r['title'] and meta['script']=='../../resources/testhelper.js' and meta['global']=='window,worker'
 path='/'+r['path'];extras[path]=raw
 title=r['title'].replace('&','&amp;').replace('<','&lt;')
 wrapper=(template % {'meta':'<title>'+title+'</title>','script':'<script src="../../resources/testhelper.js"></script>','path':path,'query':''}).encode()
 r.update(sha256=sha(raw),wrapper_sha256=sha(wrapper),manifest_variants=[v.url for v in variants])
 window_sources[r['id']]=wrapper
s.expected_name=lambda c:c['name']
base_helpers=s.helpers
s.helpers=lambda:base_helpers() | extras
def project(row):
 for c in row['calls']:
  for e in c['checks']:
   pp=subprocess.run([str(a.native.resolve())],input=json.dumps(e['request']).encode(),capture_output=True,timeout=6,check=True)
   value=json.loads(pp.stdout)
   e.update(native=value,match=all(value[k]==v for k,v in e['expected'].items()))
 return dict(row,native_complete=all(e['match'] for c in row['calls'] for e in c['checks']))
with ThreadPoolExecutor(max_workers=4) as pool:rows=list(pool.map(project,[*cases.values(),*window_cases.values()]))
stock=s.chromium_run(a.chromium.resolve(),[r for r in rows if r['id'] in cases],
                     [dict(r,source=window_sources[r['id']]) for r in rows if r['id'] in window_cases])
for r in rows:r['chromium']=stock[r['id']]
ids=sorted(r['id'] for r in rows if r['native_complete'] and r['chromium']['status']=='match')
report=dict(window_wrapper_tool_sha256=sha(wrapper_raw),revision=s.REVISION,denominator=40514,inventory_sha256=sha(s.INV.read_bytes()),prior_ledger_sha256=sha(a.ledger.read_bytes()),native_sha256=sha(a.native.read_bytes()),chromium_sha256=s.CHROME,helpers={k:sha(v) for k,v in s.helpers().items()},verified_ids=ids,results=rows)
a.output.write_bytes(gzip.compress((json.dumps(report,sort_keys=True,ensure_ascii=False,indent=2)+'\n').encode(),mtime=0))
print('verified',len(ids),collections.Counter(r['chromium']['status'] for r in rows))
for r in rows:
 print(r['id'],len(r['calls']),r['native_complete'],r['chromium']['status'],r['chromium'].get('complete_names'))
 for c in r['calls']:
  for e in c['checks']:
   if not e['match']:print(' mismatch',c['name'],e)
 if r['chromium']['status']!='match':
  for expected, observed in zip(r['calls'],r['chromium'].get('tests',[])):
   if expected['name']!=observed['name'] or observed['status']!=0:print(' stock gap',expected['name'],observed)
