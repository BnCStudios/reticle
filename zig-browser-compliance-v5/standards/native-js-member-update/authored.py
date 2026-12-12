"""Scope probes for the new member update work. No compile or network."""
import json,hashlib,subprocess,sys
from pathlib import Path
from playwright.sync_api import sync_playwright
CHROME,OUT=map(lambda v:Path(v).resolve(),sys.argv[1:3])
NATIVE=Path(sys.argv[3]).resolve() if len(sys.argv)>3 else None
assert hashlib.sha256(CHROME.read_bytes()).hexdigest()=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
CASES={
 'method_this_postfix_keeps_older_value':"""
let out={n:2,bump(){return this.n++}};
assert.sameValue(out.bump(),2);
assert.sameValue(out.n,3);
assert.sameValue(out.bump(),3);
assert.sameValue(out.n,4);
""",
 'postfix_returns_numeric_conversion_and_bigint_not_object':"""
let obj={n:'2',big:10n,nullish:null,negative:-0};
assert.sameValue(obj.n++,2);
assert.sameValue(obj.n,3);
assert.sameValue(--obj.big,9n);
assert.sameValue(obj.big--,9n);
assert.sameValue(obj.big,8n);
assert.sameValue(obj.nullish++,0);
assert.sameValue(obj.nullish,1);
assert.sameValue(obj.negative++,-0);
assert.sameValue(obj.negative,1);
""",
 'object_key_recoerces_after_tonumeric_but_expression_runs_once':"""
let log='', name='first', stored;
const key={toString(){log+='p';return name}};
function k(){log+='k';return key}
const o={get first(){log+='g';return {[Symbol.toPrimitive](hint){log+=hint[0];name='second';return 5n}}},set second(v){log+='s';stored=v}};
let result=o[k()]++;
assert.sameValue(log,'kpgnps');assert.sameValue(result,5n);assert.sameValue(stored,6n);
name='first';log='';
assert.sameValue(++o[k()],6n);assert.sameValue(stored,6n);assert.sameValue(log,'kpgnps');
""",
 'nested_bases_get_and_set_on_the_only_intermediate_receiver':"""
let log='';
const old={n:5};
const fresh={n:13};
let current=old;
const base={get inner(){log+='i';return current}};
function key(){log+='k';current=fresh;return 'n'}
assert.sameValue(base.inner[key()]++,5);
assert.sameValue(old.n,6);
assert.sameValue(fresh.n,13);
assert.sameValue(log,'ik');
""",
 'null_base_get_errors_before_key_coercion':"""
let log='';const nil=null;
const key={toString(){log+='p';return 'x'}};
function keyExpr(){log+='k';return key}
assert.throws(TypeError,function(){nil[keyExpr()]++});
assert.sameValue(log,'k');
let done;
try{++nil.name}catch(e){done=e.name}
assert.sameValue(done,'TypeError');
""",
 'getter_only_strict_and_sloppy_keep_old_numeric_result':"""
let calls=0;const o={get n(){calls++;return '7'}};
function sloppy(){return o.n++}
function strict(){'use strict';return o.n++}
assert.sameValue(sloppy(),7);
assert.throws(TypeError,strict);
assert.sameValue(calls,2);
assert.sameValue(o.n,'7');
""",
 'getter_and_setter_throws_dont_fake_numeric_completion':"""
let t='';const o={get a(){t+='g';throw 3},set a(v){t+='X'},get b(){t+='v';return 9},set b(v){t+='s';throw v}};
let a,b;try{o.a++}catch(e){a=e}
try{--o.b}catch(e){b=e}
assert.sameValue(a,3);assert.sameValue(b,8);assert.sameValue(t,'gvs');
""",
 'class_accessor_threaded_and_grouped_reference':"""
class Base { static get n(){return this.count} static set n(v){this.count=v} }
class Sub extends Base {}
Sub.count=3;
assert.sameValue((Sub.n)++,3);
assert.sameValue(++(Sub.n),5);
assert.sameValue(Sub.count,5);
assert.sameValue(Base.count,undefined);
""",
 'newline_does_not_attach_postfix_to_previous_statement':"""
let o={n:2},p={n:4};
o.n
++p.n
++o.n
--p.n
assert.sameValue(o.n,3);
assert.sameValue(p.n,4);
""",
 'symbol_update_type_error_before_set':"""
let n=0;const o={get value(){return Symbol()},set value(v){n++}};
assert.throws(TypeError,function(){o.value++});
assert.sameValue(n,0);
""",
}
src='''s=>{let hits=0;const assert={sameValue(a,b){if(!Object.is(a,b))throw Error(String(a)+' vs '+String(b));hits++;},
 throws(type,fn){try{fn()}catch(e){if(e.constructor!==type)throw e;hits++;return}throw Error('expected throw');}};Function('assert',s)(assert);return {hits};}'''
with sync_playwright() as w:
 b=w.chromium.launch(executable_path=str(CHROME),headless=True,chromium_sandbox=True)
 assert b.new_browser_cdp_session().send('Browser.getVersion')['revision']=='@03768130ff041b65ae5b9ec12e4f1902756ffb44'
 c=b.new_context(offline=True,service_workers='block')
 measured={}
 for name,source in CASES.items():
  page=c.new_page(); expected=page.evaluate(src,source); page.close()
  result=dict(source_sha256=hashlib.sha256(source.encode()).hexdigest(),chrome=expected)
  if NATIVE:
   p=subprocess.run([NATIVE,'--phase-json'],input=source,text=True,capture_output=True,check=True)
   actual=json.loads(p.stdout)
   result['candidate']=actual
  measured[name]=result
 c.close();b.close()
OUT.write_text(json.dumps(measured,indent=2)+'\n')
if NATIVE:
 assert all(x['candidate']['error_name'] is None and not x['candidate']['assertion_failed'] and x['candidate']['assertions']==x['chrome']['hits'] for x in measured.values()),measured
print('Authored update cases',len(measured),'pinned Chrome assertions',sum(x['chrome']['hits'] for x in measured.values()),'native supplied',bool(NATIVE))
