"""Author uncoupled class/iterator behaviors; compare exact unchanged scripts in both engines."""
import argparse, hashlib, json, os, subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright

D=Path(__file__).resolve().parent
R=D.parent
SHA=lambda b: hashlib.sha256(b).hexdigest()
CASES={
'computed_key_occurs_once_and_accessors_merge': """
let reads=0;
function key(){reads++;return 'slot'}
class Carrier {
  get [key()](){return this.n}
  set [key()](v){this.n=v}
  get(){return 17}
  static get value(){return this.n}
}
class Child extends Carrier {}
let d=Object.getOwnPropertyDescriptor(Carrier.prototype,'slot'), c=new Child();
assert.sameValue(reads,2); c.slot=8;
assert.sameValue(c.slot,8); assert.sameValue(c.get(),17);
assert.sameValue(d.get.name,'get slot'); assert.sameValue(d.set.name,'set slot');
assert.sameValue(d.enumerable,false); assert.sameValue(d.configurable,true);
Child.n=11; assert.sameValue(Child.value,11); assert.sameValue(Carrier.value,undefined);
""",
'computed_iterable_inherited_and_lazy_callback': """
let log='', key=Symbol.iterator;
class Carrier {get [key](){log+='g';return function(){log+='i';return [1,2].values()}}}
class Child extends Carrier {}
let j=new Child(); let list=Iterator.concat(j);
assert.sameValue(log,'g');
assert.sameValue(list.join('*'),'1*2');
assert.sameValue(log,'gi');
""",
'iterator_inherited_getters_and_return_original_throw': """
let effects='', nextCount=0, caught;
class Cursor extends Iterator {
  get next(){effects+='n';return function(){return {value:{toString(){effects+='v';throw 17}},done:++nextCount>1}}}
  get return(){effects+='r';return function(){effects+='x';throw 99}}
}
let i=new Cursor(); try{i.join({toString(){effects+='s';return '|'}})}catch(e){caught=e}
assert.sameValue(caught,17); assert.sameValue(effects,'snvrx'); assert.sameValue(nextCount,1);
""",
'separator_throws_before_next_but_iterator_result_throws_without_close': """
let log='', caught='';
class Cursor extends Iterator {
  get next(){log+='n';return function(){return {get done(){log+='d';throw 7}}}}
  get return(){log+='r';return function(){log+='x';return {}}}
}
let it=new Cursor();
try{it.join({toString(){log+='s';throw 3}})}catch(e){caught+=e}
try{it.join()}catch(e){caught+=e}
assert.sameValue(log,'srxnd');assert.sameValue(caught,'37');
""",
'callable_direct_iterator_and_result_are_objects': """
let trace='', count=0;
function cursor(){}
Object.defineProperty(cursor,'next',{get:function(){trace+='n';return function(){
  assert.sameValue(this,cursor); trace+='i'; function step(){}
  Object.defineProperty(step,'done',{get:function(){assert.sameValue(this,step);trace+='d';return count++===1}});
  Object.defineProperty(step,'value',{get:function(){assert.sameValue(this,step);trace+='v';return 'hello'}});
  return step;
}}});
Object.defineProperty(cursor,'return',{get:function(){trace+='r';throw 17}});
assert.sameValue(Iterator.prototype.join.call(cursor),'hello');
assert.sameValue(trace,'nidvid');
""",
'callable_direct_iterator_early_close_retains_receiver': """
let trace='';
function cursor(){}
Object.defineProperty(cursor,'next',{get:function(){trace+='n';return function(){return {value:2,done:false}}}});
Object.defineProperty(cursor,'return',{get:function(){assert.sameValue(this,cursor);trace+='r';return function(){
 assert.sameValue(this,cursor);trace+='x';return function closed(){};
}}});
assert.sameValue(Iterator.prototype.includes.call(cursor,2),true);
assert.sameValue(trace,'nrx');
""",
'iterator_function_parent_and_borrowed_terminal': """
assert.sameValue(Object.getPrototypeOf(Iterator.prototype.join),Function.prototype);
assert.sameValue(Reflect.getPrototypeOf(Iterator.prototype.join),Function.prototype);
assert.sameValue(Object.getOwnPropertyDescriptor(Iterator.prototype.join,'prototype'),undefined);
function cursor(){} let n=0;
cursor.next=function(){assert.sameValue(this,cursor);return {value:++n,done:n>2}};
assert.sameValue(Iterator.prototype.reduce.call(cursor,(a,v)=>a+v,0),3);
""",
'actual_class_syntax_negatives': """
assert.sameValue(typeof (class Carrier { ['constructor'](){return 73} }).prototype['constructor'],'function');
let got; try {class Carrier { static ['prototype'](){} }}catch(e){got=e.name}
assert.sameValue(got,'TypeError');
""",
}
def run_native(binary,source):
 if not binary:return None
 proc=subprocess.run([binary,'--phase-json'],input=source.encode(),capture_output=True,timeout=12)
 return json.loads(proc.stdout) if proc.returncode==0 and not proc.stderr else {'native_runner_failure':proc.returncode,'detail':proc.stderr.decode()}
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--candidate',type=Path)
parser.add_argument('--chromium',type=Path)
parser.add_argument('--baseline',type=Path,default=R/'astra-js-date-core/local-build/candidate')
parser.add_argument('--output',type=Path,required=True)
parser.add_argument('--oracle-only',action='store_true')
args=parser.parse_args()
CHROME=args.chromium or next(x for x in (R/'chromium-reference-local/browsers').rglob('chrome-headless-shell') if x.is_file())
assert SHA(CHROME.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'

run_js='''source=>{
 let hits=0;
 const sameValue=(a,b)=>{if(!Object.is(a,b))throw Error(String(a)+" not "+String(b));hits++;};
 try{Function("assert",source)({sameValue});return {hits};}
 catch(e){return {error:e.name,message:e.message,hits};}
}'''
evidence={}
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(CHROME),chromium_sandbox=True,headless=True)
 assert b.new_browser_cdp_session().send('Browser.getVersion')['revision']=='@03768130ff041b65ae5b9ec12e4f1902756ffb44'
 context=b.new_context(offline=True,service_workers='block')
 for name,source in CASES.items():
  page=context.new_page()
  chrome=page.evaluate(run_js,source)
  page.close()
  baseline=run_native(args.baseline,source)
  new=run_native(args.candidate,source)
  evidence[name]=dict(sha256=SHA(source.encode()),chrome=chrome,baseline=baseline,candidate=new)
 context.close();b.close()
args.output.write_text(json.dumps(evidence,indent=2)+'\n')
for name, row in evidence.items():
 print(name,row['chrome'],row['baseline'],row['candidate'])
assert all(row['chrome'].get('hits',0) and 'error' not in row['chrome'] for row in evidence.values())
if args.candidate:
 assert all(row['candidate'].get('assertions')==row['chrome']['hits'] and
            not row['candidate'].get('error_name') and not row['candidate'].get('assertion_failed') for row in evidence.values())
