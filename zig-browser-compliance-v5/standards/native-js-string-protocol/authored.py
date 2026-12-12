"""Local source-owned JS fixture controls. No fetched scripts, no altered originals."""
from contextlib import nullcontext
from hashlib import sha256
from pathlib import Path
import argparse,json,subprocess

CASES={
"split_get_method_sees_original_uncoerced_inputs": """
let order="";
const input={toString:function(){order+="I";return "a,b";}};
const limit={valueOf:function(){order+="L";return 0;}};
const split={};
Object.defineProperty(split,Symbol.split,{get:function(){
 assert.sameValue(this,split);order+="G";
 return function(actual, currentLimit) {
   assert.sameValue(this,split);assert.sameValue(actual,input);
   assert.sameValue(currentLimit,limit);order+="C";return "result";
 };
}});
assert.sameValue(String.prototype.split.call(input,split,limit),"result");
assert.sameValue(order,"GC");
""",
"primitive_protocol_properties_are_not_observed_but_boxes_are": """
let calls=0;
Object.defineProperty(Number.prototype,Symbol.split,{get:function(){
 calls++;return function(value,limit){"use strict";
  assert.sameValue(this,boxed);assert.sameValue(value,"a17b");assert.sameValue(limit,2);return "hook";
 };
}});
Object.defineProperty(Boolean.prototype,Symbol.replace,{get:function(){throw new RangeError();}});
Object.defineProperty(String.prototype,Symbol.split,{get:function(){throw new RangeError();}});
const boxed = new Number(17);
const parts="a17b".split(17,2);
assert.sameValue(parts[0],"a");
assert.sameValue(parts[1],"b");
assert.sameValue("ab".split("b")[0],"a");
assert.sameValue("true-end".replace(true,"head"),"head-end");
assert.sameValue(calls,0);
assert.sameValue("a17b".split(boxed,2),"hook");
assert.sameValue(calls,1);
""",
"replace_all_flags_lookup_precedes_hook_and_no_coercion_after": """
let log="";
const input={toString:function(){log+="I";return "text";}};
const flags={toString:function(){log+="s";return "g";}};
const repl={toString:function(){log+="R";return "replacement";}};
const search={};
Object.defineProperty(search,Symbol.match,{get:function(){log+="m";return 1;}});
Object.defineProperty(search,"flags",{get:function(){
 assert.sameValue(this,search);log+="f";return flags;
}});
Object.defineProperty(search,Symbol.replace,{get:function(){log+="r";return function(value,replacement){
 assert.sameValue(this,search); assert.sameValue(value,input); assert.sameValue(replacement,repl);
 log+="c";return undefined;
};}});
assert.sameValue(String.prototype.replaceAll.call(input,search,repl),undefined);
assert.sameValue(log,"mfsrc");
""",
"matchall_flags_fail_before_getmethod": """
const marker={}; let log="";
Object.defineProperty(marker,Symbol.match,{get:function(){log+="m";return true;}});
Object.defineProperty(marker,"flags",{get:function(){log+="f";return "G";},configurable:true});
Object.defineProperty(marker,Symbol.matchAll,{get:function(){log+="x";return function(){return 9;};}});
assert.throws(TypeError,function(){"text".matchAll(marker);});
assert.sameValue(log,"mf");
log="";
Object.defineProperty(marker,"flags",{value:null});
assert.throws(TypeError,function(){"text".matchAll(marker);});
assert.sameValue(log,"m");
log="";
Object.defineProperty(marker,"flags",{value:"g"});
assert.sameValue("text".matchAll(marker),9);
assert.sameValue(log,"mx");
""",
"literal_tests_isregexp_after_receiver_conversion": """
let order="";
const value={toString:function(){order+="v";return "prefix-suffix";}};
const search={toString:function(){order+="s";return "prefix";}};
Object.defineProperty(search,Symbol.match,{get:function(){order+="m";return 1;},configurable:true});
assert.throws(TypeError,function(){String.prototype.startsWith.call(value,search);});
assert.throws(TypeError,function(){String.prototype.includes.call(value,search);});
assert.throws(TypeError,function(){String.prototype.endsWith.call(value,search);});
assert.sameValue(order,"vmvmvm");
order="";
Object.defineProperty(search,Symbol.match,{get:function(){order+="m";return undefined;}});
assert.sameValue(String.prototype.startsWith.call(value,search),true);
assert.sameValue(order,"vms");
""",
"getmethod_noncallable_and_absent_are_distinct": """
let order="";
const needle={toString:function(){order+="n";return "a";}};
const input={toString:function(){order+="i";return "abc";}};
Object.defineProperty(needle,Symbol.replace,{get:function(){order+="g";return 1;},configurable:true});
assert.throws(TypeError,function(){String.prototype.replace.call(input,needle,"x");});
assert.sameValue(order,"g");
order="";
Object.defineProperty(needle,Symbol.replace,{get:function(){order+="g";return null;}});
assert.sameValue(String.prototype.replace.call(input,needle,"x"),"xbc");
assert.sameValue(order,"gin");
""",
"callable_receiver_dispatch_and_real_abrupt_get": """
function fn() {}
let seen=0;
Object.defineProperty(fn,Symbol.search,{get:function(){
 assert.sameValue(this,fn);seen++;
 return function(orig){assert.sameValue(this,fn);assert.sameValue(orig,"abc");return 23;};
}});
assert.sameValue("abc".search(fn),23);
assert.sameValue(seen,1);
const x={};
Object.defineProperty(x,Symbol.match,{get:function(){throw new RangeError();}});
assert.throws(RangeError,function(){"abc".match(x);});
assert.throws(TypeError,function(){String.prototype.match.call(null,x);});
""",
"boxed_string_override_lookup_and_receiver": """
const boxed=new String("abc");
let seen=0;
const delimiter={};
Object.defineProperty(delimiter,Symbol.split,{value:function(input){assert.sameValue(input,boxed);seen++;return "done";}});
assert.sameValue(boxed.split(delimiter),"done");
Object.defineProperty(String.prototype,"split",{value:function(){
 "use strict";assert.sameValue(typeof this,"string");return "overridden";
}});
assert.sameValue("abc".split(delimiter),"overridden");
assert.sameValue(seen,1);
""",
"string_prototype_itself_is_real_hook_argument": """
const d={};
Object.defineProperty(d,Symbol.split,{value:function(input){
 assert.sameValue(input,String.prototype);
 return 9;
}});
assert.sameValue(String.prototype.split(d),9);
""",
"observing_string_prototype_does_not_shadow_array_defaults": """
const a=[1,2];
const p=String.prototype;
assert.sameValue(String.prototype.trim.call(a),"1,2");
a.substring=String.prototype.substring;
assert.sameValue(a.substring(Infinity,-Infinity),"1,2");
const split=String.prototype.split.call(a);
assert.sameValue(split.constructor,Array);
assert.sameValue(split[0],"1,2");
""",
"fallback_utf16_literal_behavior_preserved": """
const x="a🙂b🙂";
const parts=x.split("🙂");
assert.sameValue(parts.length,3);
assert.sameValue(parts[0],"a");
assert.sameValue(parts[1],"b");
assert.sameValue(parts[2],"");
assert.sameValue(x.replaceAll("🙂","-"),"a-b-");
assert.sameValue(x.startsWith("a"),true);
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
