"""Local source-owned JS fixture controls. No fetched scripts, no altered originals."""
from contextlib import nullcontext
from hashlib import sha256
from pathlib import Path
import argparse,json,subprocess

CASES={
"branded_default_roots_and_ctor_links": """
const first = new Number(17), second = new Boolean(true);
const np = Number.prototype, bp = Boolean.prototype;
assert.sameValue(np.constructor, Number);
assert.sameValue(bp.constructor, Boolean);
assert.sameValue(Object.getPrototypeOf(np), Object.prototype);
assert.sameValue(Object.getPrototypeOf(bp), Object.prototype);
assert.sameValue(Object.getPrototypeOf(17), np);
assert.sameValue(Object.getPrototypeOf(true), bp);
assert.sameValue(Object.getPrototypeOf(first), np);
assert.sameValue(Reflect.getPrototypeOf(second), bp);
assert.sameValue(np.valueOf(), 0);
assert.sameValue(bp.toString(), "false");
assert.sameValue(first.valueOf(), 17);
assert.sameValue(second.valueOf(), true);
assert.sameValue(np instanceof Number, false);
assert.sameValue(first instanceof Number, true);
assert.sameValue(bp instanceof Boolean, false);
assert.sameValue(second instanceof Boolean, true);
""",
"number_chains_and_internal_brand_are_distinct": """
const boxed = new Number(17);
const plain = Object.create(Number.prototype);
assert.sameValue(plain instanceof Number, true);
assert.throws(TypeError, function(){ Number.prototype.valueOf.call(plain); });
Object.setPrototypeOf(boxed, null);
assert.sameValue(boxed instanceof Number, false);
assert.sameValue(Number.prototype.valueOf.call(boxed), 17);
assert.sameValue(Object.prototype.toString.call(boxed), "[object Number]");
assert.throws(TypeError, function(){ Number(boxed); });
""",
"permanent_metadata_and_shared_parse_aliases": """
const fixed = Object.getOwnPropertyDescriptor(Number, "MAX_SAFE_INTEGER");
assert.sameValue(fixed.value, 9007199254740991);
assert.sameValue(fixed.configurable, false);
assert.sameValue(fixed.writable, false);
assert.sameValue(fixed.enumerable, false);
assert.sameValue(Number.parseInt, parseInt);
assert.sameValue(Number["parseFloat"], parseFloat);
assert.sameValue(Reflect.get(Number, "parseFloat"), parseFloat);
assert.sameValue(Reflect.deleteProperty(Number, "MAX_SAFE_INTEGER"), false);
assert.sameValue(Reflect.defineProperty(Number, "MAX_SAFE_INTEGER", {value:19}), false);
function strict() { "use strict"; Number.MAX_SAFE_INTEGER = 19; }
assert.throws(TypeError, strict);
Number.MAX_SAFE_INTEGER = 19;
assert.sameValue(Number.MAX_SAFE_INTEGER, 9007199254740991);
assert.sameValue(Object.getPrototypeOf(Boolean), Function.prototype);
""",
"plain_function_descriptors_wrappers_and_receiver": """
function configure() {}
let seen = 0;
Object.defineProperty(configure, "info", {enumerable:true, get:function(){
  assert.sameValue(this, configure); seen++;
  return {value:function(){ return 19; }, writable:true, configurable:true};
}});
Object.defineProperties(Number, configure);
assert.sameValue(seen, 1);
assert.sameValue(Number.info(), 19);
Object.defineProperty(Boolean, "receive", {get:function(){ "use strict"; return this; }});
const supplied = {};
assert.sameValue(Boolean.receive, Boolean);
assert.sameValue(Reflect.get(Boolean, "receive", supplied), supplied);
assert.sameValue(Reflect.get(Boolean, "receive", 12), 12);
assert.sameValue(Reflect.deleteProperty(Number, "info"), true);
assert.sameValue(Number.info, undefined);
""",
"live_getter_receiver_and_indexed_prototype_changes": """
const before = new Number(6);
Number["prototype"]["labeled"] = function(){ "use strict"; return this; };
Object.defineProperty(Number.prototype, "sample", {get:function(){ "use strict"; return this; }});
assert.sameValue((6).sample, 6);
assert.sameValue(before.sample, before);
assert.sameValue((7).labeled(), 7);
assert.sameValue(before.labeled(), before);
Number.prototype.labeled = function(){ return 12; };
assert.sameValue((8).labeled(), 12);
""",
"wrapper_coercion_follows_real_get_and_preserves_order": """
const w = new Number(5);
let reads = 0;
Object.defineProperty(Number.prototype, "valueOf", {get:function(){
  assert.sameValue(this, w); reads++;
  return function(){ assert.sameValue(this,w); return 9; };
}, configurable:true});
assert.sameValue(Number(w), 9);
assert.sameValue(Math.abs(w), 9);
assert.sameValue(reads, 2);
w.toString = function(){return "hello";};
assert.sameValue(String(w), "hello");
const keyed = {hello:23};
assert.sameValue(keyed[w], 23);
""",
"real_deleted_inherited_method_is_not_resurrected": """
const oldValue = Number.prototype.valueOf;
const wrapper = new Number(5);
assert.sameValue(Reflect.deleteProperty(Number.prototype, "toString"), true);
assert.sameValue(Reflect.deleteProperty(Number.prototype, "valueOf"), true);
assert.sameValue(Number.prototype.valueOf, Object.prototype.valueOf);
assert.sameValue(wrapper.valueOf(), wrapper);
assert.sameValue(wrapper.toString(), "[object Number]");
assert.sameValue(Number.isNaN(Number(wrapper)), true);
assert.sameValue(oldValue.call(wrapper), 5);
""",
"same_realm_construction_constructor_side_effects": """
function F(){}
const custom = {};
F.prototype = custom;
let calls = 0;
const v = {valueOf:function(){ calls++; return 23; }};
const w = Reflect.construct(Number, [v], F);
assert.sameValue(calls, 1);
assert.sameValue(Object.getPrototypeOf(w), custom);
assert.sameValue(Number.prototype.valueOf.call(w), 23);
assert.sameValue(w instanceof F, true);
assert.sameValue(w instanceof Number, false);
F.prototype = 19;
assert.sameValue(Object.getPrototypeOf(Reflect.construct(Boolean, [true], F)), Boolean.prototype);
const bound = Boolean.bind(null, true);
const b = new bound();
assert.sameValue(b instanceof Boolean, true);
assert.sameValue(b instanceof bound, true);
assert.sameValue(b.valueOf(), true);
assert.sameValue(new Number.prototype.constructor(19).valueOf(), 19);
assert.throws(TypeError, function(){ Reflect.construct(Number.parseInt, []); });
""",
"symbol_coercion_failure_does_not_publish_a_box": """
let calls = 0;
const input = { valueOf:function(){ calls++; return Symbol("marker"); } };
assert.throws(TypeError, function(){new Number(input);});
assert.sameValue(calls, 1);
assert.throws(TypeError, function(){Number(Symbol("marker"));});
assert.sameValue(Boolean(input), true);
assert.sameValue(calls, 1);
""",
"number_wrappers_preserve_signed_zero_and_chromium_key_order": """
const p = Number.prototype;
assert.sameValue(Number(-0), -0);
assert.sameValue((new Number(-0)).valueOf(), -0);
const primitive = { valueOf:function(){ return -0; } };
assert.sameValue(Reflect.construct(Number,[primitive]).valueOf(), -0);
assert.sameValue(Object.getOwnPropertyNames(Number).join(","),
  "length,name,prototype,isFinite,isInteger,isNaN,isSafeInteger,parseFloat,parseInt,MAX_VALUE,MIN_VALUE,NaN,NEGATIVE_INFINITY,POSITIVE_INFINITY,MAX_SAFE_INTEGER,MIN_SAFE_INTEGER,EPSILON");
assert.sameValue(Object.getOwnPropertyNames(p).join(","),
  "constructor,toExponential,toFixed,toPrecision,toString,valueOf,toLocaleString");
assert.sameValue(Object.getOwnPropertyNames(Boolean.prototype).join(","), "constructor,toString,valueOf");
const d = Object.getOwnPropertyDescriptor(p, "toLocaleString");
assert.sameValue(d.value === Object.prototype.toLocaleString, false);
assert.sameValue(d.value.name, "toLocaleString");
assert.sameValue(d.value.length, 0);
assert.throws(TypeError,function(){d.value.call({});});
""",
"same_realm_new_target_prototype_get_happens_after_conversion": """
let order = "";
function F() { throw new RangeError(); }
const newTarget = F.bind(null);
const proto = {};
Object.defineProperty(newTarget, "prototype", { get:function(){
  assert.sameValue(this,newTarget); order += "p"; return proto;
}});
const value = { valueOf:function(){ order += "v"; return 13; } };
const list = {};
Object.defineProperty(list,"length",{get:function(){order+="l";return 1;}});
Object.defineProperty(list,"0",{get:function(){order+="i";return value;}});
const wrapper = Reflect.construct(Number,list,newTarget);
assert.sameValue(order,"livp");
assert.sameValue(Object.getPrototypeOf(wrapper),proto);
assert.sameValue(Number.prototype.valueOf.call(wrapper),13);
order="";
const bad = {valueOf:function(){order+="x";throw new RangeError();}};
assert.throws(RangeError,function(){Reflect.construct(Number,[bad],newTarget);});
assert.sameValue(order,"x");
""",
"ordinary_boolean_fast_path_retained": """
assert.sameValue(Boolean(0), false);
assert.sameValue(Boolean(4), true);
assert.sameValue(Number.isFinite(8), true);
assert.sameValue(Number.isFinite("8"), false);
assert.sameValue(Number.parseInt("22x"), 22);
""",
}
def native(bin,src):
 p=subprocess.run([bin,"--phase-json"],input=src.encode(),capture_output=True,timeout=15)
 if not p.stdout or p.stderr or p.returncode:return {"process":p.returncode,"stderr":p.stderr.decode()}
 return json.loads(p.stdout)
def main():
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument("--native",required=True)
 parser.add_argument("--baseline")
 parser.add_argument("--chromium")
 parser.add_argument("--output",required=True)
 a=parser.parse_args()
 results={}
 for name,src in CASES.items():
  results[name]={"native":native(a.native,src),"source_sha256":sha256(src.encode()).hexdigest()}
  if a.baseline:results[name]["baseline"]=native(a.baseline,src)
 if a.chromium:
  from playwright.sync_api import sync_playwright
  assert sha256(Path(a.chromium).read_bytes()).hexdigest()=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
  with sync_playwright() as play:
   browser=play.chromium.launch(executable_path=a.chromium,chromium_sandbox=True,headless=True)
   assert browser.new_browser_cdp_session().send("Browser.getVersion")["revision"]=="@03768130ff041b65ae5b9ec12e4f1902756ffb44"
   with browser.new_context(offline=True,service_workers="block") as ctx:
    page=ctx.new_page()
    for name,src in CASES.items():
     case=ctx.new_page()
     result=case.evaluate("""(s)=>{
       let count=0;
       const assert={sameValue(a,b){count++;if(!Object.is(a,b))throw Error('sameValue');},
          throws(type,body){count++;try{body();}catch(e){if(e.constructor===type)return;throw e;}throw Error('missing throw');}};
       try {new Function('assert',s)(assert);return {count};} catch(e){return {count, error:e.name+': '+e.message};}
     }""",src)
     results[name]["chromium"]=result
     case.close()
   browser.close()
 Path(a.output).write_text(json.dumps(results,indent=2)+"\n")
 print({name:(row["native"].get("error_name"),row["native"].get("assertions"),row.get("chromium"))
        for name,row in results.items()})
if __name__=="__main__":main()
