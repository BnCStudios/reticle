"""Local source-owned JS fixture controls. No fetched scripts, no altered originals."""
from contextlib import nullcontext
from hashlib import sha256
from pathlib import Path
import argparse,json,subprocess

CASES={
"array_callbacks_share_identity": """
function source(a,b,c) {};
source[0] = 13;
let getterCalls = 0, callbackCalls = 0;
Object.defineProperty(source, "2", {get:function() {
  assert.sameValue(this, source); getterCalls++;
  return 8;
}});
const mapped = Array.prototype.map.call(source, function(v,i,o) {
  assert.sameValue(o, source); callbackCalls++;
  return v + i;
});
assert.sameValue(mapped.length, 3);
assert.sameValue(mapped[0], 13);
assert.sameValue(Object.hasOwn(mapped, "1"), false);
assert.sameValue(mapped[2], 10);
assert.sameValue(getterCalls, 1);
assert.sameValue(callbackCalls, 2);
""",
"array_getter_and_hole_rules": """
function source(a,b,c) {};
source[0] = 3;
source[2] = undefined;
assert.sameValue(Array.prototype.indexOf.call(source, undefined), 2);
assert.sameValue(Array.prototype.lastIndexOf.call(source, undefined), 2);
assert.sameValue(Array.prototype.includes.call(source, undefined), true);
const copy = Array.prototype.slice.call(source, 1);
assert.sameValue(copy.length, 2);
assert.sameValue(Object.hasOwn(copy, "0"), false);
assert.sameValue(Object.hasOwn(copy, "1"), true);
assert.sameValue(Array.prototype.join.call(source, "|"), "3||");
assert.sameValue(Array.prototype.at.call(source, -3), 3);
""",
"callable_array_from_observes_to_length": """
function source(a,b) {};
source[0] = 7;
const copy = Array.from(source);
assert.sameValue(copy.length, 2);
assert.sameValue(copy[0], 7);
assert.sameValue(Object.hasOwn(copy, "1"), true);
assert.sameValue(copy[1], undefined);
""",
"length_read_first_and_once": """
function source(a,b) {};
let reads = 0;
Object.defineProperty(source, "length", {get:function() {
 assert.sameValue(this, source);
 reads++;
 return 1;
}});
source[0] = 7;
assert.throws(TypeError, function(){ Array.prototype.map.call(source, null); });
assert.sameValue(reads, 1);
assert.sameValue(Array.prototype.map.call(source, x => x * 2)[0], 14);
assert.sameValue(reads, 2);
""",
"callable_descriptor_get_keeps_this": """
function fields() {}
let reads = 0;
Object.defineProperty(fields, "value", {get:function() {
 assert.sameValue(this, fields);
 reads++;
 return 19;
}});
const out = {};
Object.defineProperty(out, "count", fields);
assert.sameValue(out.count, 19);
assert.sameValue(reads, 1);
""",
"bulk_conversion_completes_before_any_publication": """
function fields() {}
const out = {};
Object.defineProperty(fields, "first", {enumerable:true, get:function() {
  assert.sameValue(this, fields);
  return {value:1};
}});
Object.defineProperty(fields, "second", {enumerable:true, get:function() {
  assert.sameValue(this, fields);
  assert.sameValue(Object.hasOwn(out, "first"), false);
  throw new RangeError();
}});
assert.throws(RangeError, function() {Object.defineProperties(out, fields);});
assert.sameValue(Object.hasOwn(out, "first"), false);
assert.sameValue(Object.hasOwn(out, "second"), false);
""",
"ordinary_callable_integrity_keeps_identity": """
function f(a) { return a; }
f.notes = 4;
assert.sameValue(Object.freeze(f), f);
assert.sameValue(Object.isFrozen(f), true);
assert.sameValue(Object.isSealed(f), true);
assert.sameValue(Object.isExtensible(f), false);
assert.sameValue(Reflect.set(f, "notes", 99), false);
assert.sameValue(Reflect.set(f, "new", 99), false);
assert.sameValue(Reflect.deleteProperty(f, "notes"), false);
assert.sameValue(f.notes, 4);
assert.sameValue(f(6), 6);
""",
"strict_and_sloppy_integrity_writes": """
function f() {}
f.x = 1;
Object.freeze(f);
function sloppy() { f.x = 2; return f.x; }
function strict() { "use strict"; f.x = 2; }
assert.sameValue(sloppy(), 1);
assert.throws(TypeError, strict);
assert.sameValue(Reflect.defineProperty(f, "x", {value:2}), false);
assert.sameValue(Reflect.defineProperty(f, "x", {value:1}), true);
assert.sameValue(f.x, 1);
""",
"reflect_on_callable_uses_supplied_receiver": """
function f() {}
const explicit = {q:3};
Object.defineProperty(f, "p", {get:function(){ "use strict"; return this; },set:function(v) {
 "use strict"; assert.sameValue(this, explicit); this.q = v;
}});
assert.sameValue(Reflect.get(f, "p"), f);
assert.sameValue(Reflect.get(f, "p", explicit), explicit);
assert.sameValue(Reflect.get(f, "p", 17), 17);
assert.sameValue(Reflect.has(f, "p"), true);
assert.sameValue(Reflect.set(f, "p", 24, explicit), true);
assert.sameValue(explicit.q, 24);
""",
"primitive_baseline_not_a_callable_backing": """
assert.sameValue(Object.isFrozen(17), true);
assert.sameValue(Object.preventExtensions("id"), "id");
assert.throws(TypeError, function(){ Reflect.preventExtensions(17); });
assert.throws(TypeError, function(){ Array.prototype.some.call(null, ()=>true); });
assert.sameValue(Array.prototype.indexOf.call("ab", "b"), 1);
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
     result=page.evaluate("""(s)=>{
       let count=0;
       const assert={sameValue(a,b){count++;if(!Object.is(a,b))throw Error('sameValue');},
          throws(type,body){count++;try{body();}catch(e){if(e.constructor===type)return;throw e;}throw Error('missing throw');}};
       try {new Function('assert',s)(assert);return {count};} catch(e){return {count, error:e.name+': '+e.message};}
     }""",src)
     results[name]["chromium"]=result
   browser.close()
 Path(a.output).write_text(json.dumps(results,indent=2)+"\n")
 print({name:(row["native"].get("error_name"),row["native"].get("assertions"),row.get("chromium"))
        for name,row in results.items()})
if __name__=="__main__":main()
