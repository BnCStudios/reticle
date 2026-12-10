"""Complete exact WPT shorthand-testcommon.js originals, with native declaration state."""
import argparse,collections,gzip,hashlib,importlib.util,json,re,subprocess,sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
p=argparse.ArgumentParser()
for k in ('standards','ledger','chromium','native','output'):p.add_argument('--'+k,type=Path,required=True)
p.add_argument('--select',default='.*');p.add_argument('--stock-all',action='store_true')
p.add_argument("--retain-v91",action="store_true")
a=p.parse_args()
m=importlib.util.spec_from_file_location('exact',a.standards/'goal-css47/cssom-exact.py');s=importlib.util.module_from_spec(m);m.loader.exec_module(s)
sha=lambda b:hashlib.sha256(b).hexdigest()
assert sha(a.chromium.read_bytes())==s.CHROME
helpers={**s.HELPERS,'/css/support/shorthand-testcommon.js':'15e7cf8edf567855393e8fba6e2f5efbd735181d'}
s.HELPERS=helpers
short='/css/support/shorthand-testcommon.js'
parsing='/css/support/parsing-testcommon.js'
class Fixture(s.Fixture):
 def __init__(self,raw):
  from html.parser import HTMLParser
  HTMLParser.__init__(self,convert_charrefs=False)
  self.script=None;self.helpers=[];self.scripts=[];self.doctypes=0;self.started=False;self.target=False
  if len(raw)>65536 or b'\0' in raw:raise s.Refusal('document_bounds')
  self.feed(raw.decode());self.close()
  if self.script is not None or self.doctypes!=1 or not self.scripts or short not in self.helpers or len(self.helpers)!=len(set(self.helpers)) or '/resources/testharness.js' not in self.helpers:raise s.Refusal('incomplete_shorthand_helper_document')
 def handle_starttag(self,tag,attrs):
  if tag=='script' and 'src' not in dict(attrs) and parsing not in self.helpers and short in self.helpers:
   self.helpers.append(parsing)
   try:super().handle_starttag(tag,attrs)
   finally:assert self.helpers.pop()==parsing
  else:super().handle_starttag(tag,attrs)
TOK=re.compile(s.TOKEN.pattern+'|[{}:]')
def fixture_calls(text):
 ts=[];pos=0
 while pos<len(text):
  next=TOK.match(text,pos)
  if not next:raise s.Refusal('unproved_shorthand_script_token')
  t=next[0];pos=next.end()
  if not t.isspace() and not t.startswith(('//','/*')):ts.append(t)
 pos=0
 def peek():return ts[pos] if pos<len(ts) else ''
 def take(exp=None):
  nonlocal pos
  t=peek()
  if not t or exp is not None and t!=exp:raise s.Refusal('unproved_shorthand_call_shape')
  pos+=1;return t
 def literal():
  v=s.str_lit(take())
  if s.URL.search(v):raise s.Refusal('resource_or_complex_value')
  return v
 def name():
  v=literal()
  if not s.NAME.fullmatch(v):raise s.Refusal('unproved_property_name')
  return v
 cases=[]
 while peek():
  start=pos
  kind=take()
  if kind in {'test_valid_value','test_invalid_value'}:
   while peek()!=';':take()
   take(';')
   cases+=s.parse_calls(' '.join(ts[start:pos]))
   continue
  if kind!='test_shorthand_value':raise s.Refusal('unproved_helper_call')
  take('(');prop=name();take(',');value=literal();take(',');take('{')
  mapped={}
  while peek()!='}':
   member=name();take(':');got=literal()
   if member in mapped or member==prop or len(mapped)>=32:raise s.Refusal('duplicate_or_excess_longhand')
   mapped[member]=got
   if peek()!='}':take(',')
  take('}');take(')');take(';')
  if not mapped:raise s.Refusal('empty_mapping')
  cases += [dict(property=prop,value=value,member=m,want=v) for m,v in sorted(mapped.items())]
  cases.append(dict(property=prop,value=value,remove=sorted(mapped)))
 return cases
normal_name=s.expected_name
def expected(c):
 if 'accepted' in c:return normal_name(c)
 prefix="e.style['"+c['property']+"'] = "+json.dumps(c['value'],ensure_ascii=False,separators=(',',':'))+" should "
 return prefix+('set '+c['member'] if 'member' in c else 'not set unrelated longhands')
s.expected_name=expected
prior=json.loads(a.ledger.read_bytes());old=set(prior['verified_urls'])
assert prior['revision']==s.REVISION and len(old)==prior['verified'] and prior['denominator']==40514
retain=set(prior['new_by_lane']['cssom']) if a.retain_v91 else set()
records=s.git_blobs(s.TREE);s.seal(s.INV,records)
sys.path.insert(0,str(s.SOURCE/'tools'))
import localpaths
from manifest.sourcefile import SourceFile
rows=[];excluded=collections.Counter()
for r in json.loads(s.INV.read_bytes())['files']:
 path=r['path'];ident='/'+path
 if r['type']!='testharness' or not re.search(a.select,ident) or not path.endswith(('.html','.htm')):continue
 if a.retain_v91 and ident not in retain or not a.retain_v91 and ident in old:continue
 raw=s.verified_bytes(s.SOURCE/path,records[path])
 if b'test_shorthand_value(' not in raw:continue
 try:
  doc=Fixture(raw); calls=[c for script in doc.scripts for c in fixture_calls(script)]
  if not 1<=len(calls)<=512 or len({expected(c) for c in calls})!=len(calls):raise s.Refusal('partial_or_duplicate')
  kind,vars=SourceFile(str(s.SOURCE),path,'/',hash=records[path][1],contents=raw).manifest_items()
  if kind!='testharness' or [v.url for v in vars]!=[ident]:raise s.Refusal('not_single_original_variant')
 except (s.Refusal,UnicodeError) as ex:
  excluded[str(ex)]+=1;continue
 rows.append(dict(id=ident,path=path,blob=records[path][1],sha256=sha(raw),helpers=doc.helpers,calls=calls))
def call(actions,prop=None):
 q=dict(op='declarations',decl_actions=actions,property=prop)
 p=subprocess.run([str(a.native.resolve())],input=json.dumps(q,ensure_ascii=False).encode(),capture_output=True,timeout=7)
 if p.returncode or p.stderr:return {'status':'error','exit':p.returncode}
 return json.loads(p.stdout)
def setter(prop,value):
 return dict(action='set',property=prop,value=value)
def remove(prop):
 return dict(action='remove',property=prop)
def scan(c):
 prop=c['property'];v=c['value'];setvalue=setter(prop,v)
 if 'accepted' in c:
  got=call([setvalue],prop);status=got['status']=='valid'
  passed=status and got['text'] in c['expected'] if c['accepted'] else status and got['text']==''
  if passed and c['accepted']:passed=call([setter(prop,got['text'])],prop).get('text')==got['text']
  return dict(expect=expected(c),observed=got,pass_=passed)
 if 'member' in c:
  name=c['member'];get=call([setvalue],name);r=call([setvalue,remove(name),setter(name,get.get('text',''))],name)
  return dict(expect=expected(c),observed=get,roundtrip=r,pass_=get.get('status')==r.get('status')=='valid' and get['text']==r['text']==c['want'])
 first=call([setvalue]);after=call([setvalue,*map(remove,c['remove'])])
 return dict(expect=expected(c),observed=first,after=after,pass_=first.get('status')==after.get('status')=='valid' and first['count']>0 and after['count']==0)
def examine(row):
 tests=[scan(c) for c in row['calls']]
 return dict(row,native=tests,native_complete=all(t['pass_'] for t in tests))
with ThreadPoolExecutor(max_workers=4) as pool:rows=list(pool.map(examine,rows))
candidates=[r for r in rows if r['native_complete'] or a.stock_all]
print('admitted',len(rows), 'native-complete',sum(r['native_complete'] for r in rows),'stock',len(candidates),'excluded',excluded,flush=True)
stock=s.chromium_run(a.chromium.resolve(),candidates,[])
for row in rows:row['chromium']=stock.get(row['id'],{'status':'not_attempted_native'})
ids=sorted(r['id'] for r in rows if r['native_complete'] and r['chromium']['status']=='match')
out=dict(revision=s.REVISION,chromium_sha256=s.CHROME,denominator=40514,inventory_sha256=sha(s.INV.read_bytes()),prior_ledger_sha256=sha(a.ledger.read_bytes()),native_sha256=sha(a.native.read_bytes()),helpers={x:sha(b) for x,b in s.helpers().items()},verified_ids=ids,excluded=excluded,results=rows)
a.output.write_bytes(gzip.compress((json.dumps(out,indent=2,sort_keys=True,ensure_ascii=False)+'\n').encode(),mtime=0))
print('verified',len(ids),'stock',collections.Counter(r['chromium']['status'] for r in rows),flush=True);print(*ids,sep='\n')
