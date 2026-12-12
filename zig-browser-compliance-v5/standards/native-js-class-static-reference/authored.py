"""Bounded authored static reference proof; say python authored.py chrome prior candidate out."""
import hashlib,json,subprocess,sys
from pathlib import Path
from playwright.sync_api import sync_playwright
chrome,previous,candidate,out=map(lambda s:Path(s).resolve(),sys.argv[1:])
assert hashlib.sha256(chrome.read_bytes()).hexdigest()=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
CASES={
'plain_set_does_not_get_and_returns_rhs': """
let trace='';
class C {
 static get x(){trace+='g';return this.n}
 static set x(v){trace+='s';this.n=v}
}
let result=(C.x=8);
assert.sameValue(result,8); assert.sameValue(trace,'s');
assert.sameValue(C.x,8); assert.sameValue(C.n,8);
assert.sameValue(trace,'sg'); assert.sameValue(Object.prototype.hasOwnProperty.call(C,'x'),true);
""",
'computed_compound_retains_original_receiver_through_rhs': """
let trace='';
class Base {
 static get n(){trace+='g';assert.sameValue(this,Child); return 2}
 static set n(v){trace+='s';assert.sameValue(this,Child); this.answer=v}
}
class Child extends Base {}
class Other extends Base {}
let target=Child;
function key(){trace+='k';return 'n'}
function rhs(){trace+='r';target=Other;return 5}
let result=(target[key()]+=rhs());
assert.sameValue(result,7);assert.sameValue(trace,'kgrs');
assert.sameValue(Child.answer,7);assert.sameValue(Base.answer,undefined);
assert.sameValue(Object.getOwnPropertyDescriptor(Child,'n'),undefined);
""",
'getter_only_sloppy_noop_and_strict_typeerror': """
let trace='';
class Base { static get x(){trace+='g';return 3} }
class Child extends Base {}
function sloppy(){return Child.x=9}
function strict(){'use strict'; return Child.x=9}
assert.sameValue(sloppy(),9);assert.throws(TypeError,strict);
assert.sameValue(trace,'');assert.sameValue(Child.x,3);assert.sameValue(trace,'g');
assert.sameValue(Object.getOwnPropertyDescriptor(Child,'x'),undefined);
""",
'inherited_data_uses_separate_owner_and_property_attributes': """
class Base {} class Child extends Base {}
Object.defineProperty(Base,'x',{value:1,writable:true,configurable:true});
Object.defineProperty(Base,'locked',{value:5,writable:false,configurable:true});
Child.x=7; Child.locked=8;
assert.sameValue(Base.x,1);assert.sameValue(Child.x,7); assert.sameValue(Child.locked,5);
assert.sameValue(Object.getOwnPropertyDescriptor(Child,'x').enumerable,true);
assert.sameValue(Object.getOwnPropertyDescriptor(Child,'locked'),undefined);
assert.throws(TypeError,function(){'use strict';Child.locked=8});
let p=Child.prototype;
Child.prototype={};
assert.sameValue(Child.prototype,p);
assert.throws(TypeError,function(){'use strict';Child.prototype={}});
""",
'computed_symbol_lookup_and_inherited_setter_receiver': """
let token=Symbol('token'), calls=0;
class Base {
 static get [token](){return this.data}
 static set [token](v){calls++;assert.sameValue(this,Child);this.data=v}
}
class Child extends Base {}
function key(){calls++;return token}
Child[key()]=13;
assert.sameValue(calls,2); assert.sameValue(Child[token],13);
assert.sameValue(Object.getOwnPropertyDescriptor(Child,token),undefined);
""",
'order_when_key_getter_rhs_or_setter_throws': """
let trace='';
class Base {
 static get x(){trace+='g';throw 12}
 static set x(v){trace+='s';throw v}
}
class Child extends Base {}
function badKey(){trace+='k';throw 8}
function rhs(){trace+='r';return 9}
let errors='';
try{Child[badKey()]=rhs()}catch(e){errors+=e}
try{Child.x+=rhs()}catch(e){errors+=e}
try{Child.x=rhs()}catch(e){errors+=e}
assert.sameValue(trace,'kgrs');assert.sameValue(errors,'8129');
""",
'reflect_get_set_has_keep_explicit_receiver': """
class Base {
 static get val(){return this.payload}
 static set val(v){this.payload=v}
 static get fixed(){return 5}
}
class Child extends Base {}
let obj={};
assert.sameValue(Reflect.has(Child,'val'),true);
assert.sameValue(Reflect.has(Child,'missing'),false);
assert.sameValue(Reflect.set(Base,'val',12,Child),true);
assert.sameValue(Reflect.get(Base,'val',Child),12);
assert.sameValue(Reflect.set(Child,'val',19,obj),true);
assert.sameValue(Reflect.get(Child,'val',obj),19);
assert.sameValue(Reflect.get(Base,'val'),undefined);
assert.sameValue(Reflect.set(Child,'fixed',4),false);
assert.sameValue(Reflect.set({},'field',8,Child),true);
assert.sameValue(Child.field,8);
""",
'safe_own_key_does_not_change_class_ancestry': """
class Base {
 static set ['__proto__'](v){this.tag=v}
}
class Child extends Base {}
Child['__proto__']={newTag:true};
assert.sameValue(Child.tag.newTag,true);
assert.sameValue(Object.getOwnPropertyDescriptor(Child,'__proto__'),undefined);
assert.sameValue(Object.getPrototypeOf(Child),Base);
assert.sameValue(Object.getPrototypeOf(Child.prototype),Base.prototype);
""",
'logical_reference_short_circuits_and_no_extra_key_eval': """
let trace='';
class Base {
 static get x(){trace+='g';return this.saved}
 static set x(v){trace+='s';this.saved=v}
}
class Child extends Base {}
function key(){trace+='k';return 'x'}
function rhs(){trace+='r';return 8}
assert.sameValue((Child[key()]??=rhs()),8);
assert.sameValue((Child[key()]||=rhs()),8);
assert.sameValue((Child[key()]&&=rhs()),8);
assert.sameValue(trace,'kgrskgkgrs');
""",
'object_key_is_coerced_at_put_for_simple_assignment': """
let trace='';
class C { static set x(v){trace+='s';this.value=v} }
let keyValue={toString(){trace+='p';return 'x'}};
function key(){trace+='k';return keyValue}
function rhs(){trace+='r';return 5}
function badRhs(){trace+='e';throw 7}
assert.sameValue((C[key()]=rhs()),5);
assert.sameValue(C.value,5);assert.sameValue(trace,'krps');
let caught;try{C[key()]=badRhs()}catch(e){caught=e}
assert.sameValue(caught,7);assert.sameValue(trace,'krpske');
let badKey={toString(){trace+='p';throw 9}};
try{C[badKey]=rhs()}catch(e){caught=e}
assert.sameValue(trace,'krpskerp');assert.sameValue(caught,9);
""",
'object_key_is_recoerced_on_put_for_chromium_compound_logical': """
let trace='', name='x';
class C {
 static get x(){trace+='g';return 1}
 static set y(v){trace+='s';this.last=v}
}
let keyValue={toString(){trace+='p';return name}};
function key(){trace+='k';return keyValue}
function rhs(){trace+='r';name='y';return 8}
assert.sameValue((C[key()]+=rhs()),9);
assert.sameValue(trace,'kpgrps');assert.sameValue(C.last,9);
name='x';trace='';
assert.sameValue((C[key()]||=rhs()),1);
assert.sameValue(trace,'kpg');
name='x';trace='';
assert.sameValue((C[key()]&&=rhs()),8);
assert.sameValue(trace,'kpgrps');assert.sameValue(C.last,8);
""",
}
DELETE="""
class Parent { static get x(){return 8} }
class Child extends Parent { static get x(){return 9} }
assert.sameValue(delete Child.x,true);
assert.sameValue(Child.x,8);
assert.sameValue(Object.getOwnPropertyDescriptor(Child,'x'),undefined);
assert.sameValue(delete Child.x,true);
assert.sameValue(Parent.x,8);
assert.sameValue(delete Child.prototype,false);
assert.throws(TypeError,function(){'use strict';delete Child.prototype});
"""
HOLDS={
 'member_postfix':'var box={n:0};var old=box.n++;',
 'call_result_simple_assignment':'class C {} function get(){return C} get().x=1;',
 'prototype_change_stays_held':'class C {}; Reflect.setPrototypeOf(C,null);',
 'integrity_change_stays_held':'class C {}; Reflect.preventExtensions(C);',
}
def native(engine,code):
 r=subprocess.run([engine,'--phase-json'],input=code,text=True,capture_output=True,check=True)
 assert not r.stderr,r.stderr
 return json.loads(r.stdout)
shim='''source=>{
 let hits=0;
 const sameValue=(a,b)=>{if(!Object.is(a,b))throw Error(String(a)+" not "+String(b));hits++;};
 const throws=(ctor,f)=>{try{f()}catch(e){if(e.constructor===ctor){hits++;return;}throw e;}throw Error("expected throw")};
 try{Function("assert",source)({sameValue,throws});return {hits};}
 catch(e){return {error:e.name,message:e.message,hits};}
}'''
records={}
with sync_playwright() as p:
 browser=p.chromium.launch(executable_path=str(chrome),headless=True,chromium_sandbox=True)
 assert browser.new_browser_cdp_session().send('Browser.getVersion')['revision']=='@03768130ff041b65ae5b9ec12e4f1902756ffb44'
 context=browser.new_context(offline=True,service_workers='block')
 for key,code in {**CASES,'separate_delete_boundary':DELETE}.items():
  page=context.new_page()
  oracle=page.evaluate(shim,code);page.close()
  a=native(previous,code);b=native(candidate,code)
  assert a['error_name'] and not b['error_name'] and not b['assertion_failed'] and oracle=={'hits':b['assertions']},(key,a,b,oracle)
  records[key]=dict(sha256=hashlib.sha256(code.encode()).hexdigest(),chrome=oracle,prior=a,native=b)
 context.close();browser.close()
assert sum(records[k]['native']['assertions'] for k in CASES)==66
assert records['separate_delete_boundary']['native']['assertions']==7
holds={}
for key,code in HOLDS.items():
 a=native(previous,code); b=native(candidate,code)
 phase='parse' if key in ('member_postfix','call_result_simple_assignment') else 'runtime'
 assert a==b==dict(phase=phase,error_name='InvalidSyntax' if phase=='parse' else 'UnsupportedSyntax',assertions=0,assertion_failed=False),(key,a,b)
 holds[key]=dict(source=code,candidate=b)
out.write_text(json.dumps(dict(authored=records,holds=holds),indent=2)+'\n')
print('11 authored programs /66 static assertions, 7 separate deletion assertions and 4 explicit holds verified')
