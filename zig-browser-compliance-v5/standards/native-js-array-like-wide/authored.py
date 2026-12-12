"""Local source-owned JS fixture controls. No fetched scripts, no altered originals."""
from contextlib import nullcontext
from hashlib import sha256
from pathlib import Path
import argparse,json,subprocess

CASES={
"exact_high_index_reads_and_callback_receiver": """
const n = 9007199254740991, end = n - 1;
const a = {length:n};
a[end] = "last";
assert.sameValue(Array.prototype.at.call(a, -1), "last");
assert.sameValue(Array.prototype.indexOf.call(a, "last", end), end);
assert.sameValue(Array.prototype.lastIndexOf.call(a, "last"), end);
assert.sameValue(Array.prototype.includes.call(a, "last", -1), true);
assert.sameValue(Array.prototype.findLastIndex.call(a, function(v,i,source) {
  assert.sameValue(v,"last"); assert.sameValue(i,end); assert.sameValue(source,a); return true;
}), end);
assert.sameValue(Array.prototype.at.call(a, Infinity), undefined);
""",
"high_pop_get_delete_and_length_set_order": """
const n = 9007199254740991, a = {};
let order = "";
Object.defineProperty(a,"length",{get:function(){order+="l";return n;},set:function(v){
 assert.sameValue(this,a);
 assert.sameValue(v,n-1);
 assert.sameValue(Object.hasOwn(a,"9007199254740990"),false);
 order+="s";
}});
Object.defineProperty(a,"9007199254740990",{configurable:true,get:function(){
 assert.sameValue(this,a);order+="g";return 23;
}});
assert.sameValue(Array.prototype.pop.call(a),23);
assert.sameValue(order,"lgs");
""",
"high_append_uses_set_and_keeps_exact_named_key": """
const n=9007199254740991, a = {length:n-1};
let order = "";
Object.defineProperty(a,"9007199254740990",{set:function(x){
 assert.sameValue(this,a); assert.sameValue(x,17); assert.sameValue(a.length,n-1);order+="i";
}});
assert.sameValue(Array.prototype.push.call(a,17),n);
assert.sameValue(a.length,n);
assert.sameValue(order,"i");
""",
"overflow_precedes_writes_but_follows_observable_input_coercion": """
let order="";
const a={};
Object.defineProperty(a,"length",{get:function(){order+="l";return Infinity;},set:function(){order+="w";}});
Object.defineProperty(a,"9007199254740991",{set:function(){order+="i";}});
assert.throws(TypeError,function(){Array.prototype.push.call(a,1);});
assert.sameValue(order,"l");
order="";
assert.throws(TypeError,function(){Array.prototype.unshift.call(a,1);});
assert.sameValue(order,"l");
order="";
const start={valueOf:function(){order+="b";return -1;}};
const count={valueOf:function(){order+="c";return 0;}};
assert.throws(TypeError,function(){Array.prototype.splice.call(a,start,count,1);});
assert.sameValue(order,"lbc");
""",
"slice_high_window_inherits_values_preserves_holes": """
const n=9007199254740991, p={};
const a=Object.create(p);
a.length=n;
let reads=0;
Object.defineProperty(p,"9007199254740988",{get:function(){
 assert.sameValue(this,a); reads++; return "inherited";
}});
a[n-1]="last";
const r=Array.prototype.slice.call(a,-3);
assert.sameValue(r.length,3);
assert.sameValue(r[0],"inherited");
assert.sameValue(Object.hasOwn(r,"1"),false);
assert.sameValue(r[2],"last");
assert.sameValue(reads,1);
""",
"copywithin_backward_and_named_index_canonical_split": """
const n=9007199254740991, a={length:n};
a[n-3]="a"; a[n-2]="b"; a[n-1]="c";
assert.sameValue(Array.prototype.copyWithin.call(a,-2,-3,-1),a);
assert.sameValue(a[n-3],"a");
assert.sameValue(a[n-2],"a");
assert.sameValue(a[n-1],"b");
a["04294967295"]="leading zero";
assert.sameValue(Array.prototype.fill.call(a,"marked",4294967295,4294967296),a);
assert.sameValue(a[4294967295],"marked");
assert.sameValue(a["04294967295"],"leading zero");
""",
"splice_small_tail_retains_order_and_bounds": """
const n=9007199254740991, a={length:n};
a[n-2]="prev"; a[n-1]="last";
const d=Array.prototype.splice.call(a,-2,2,"replace");
assert.sameValue(d.length,2);
assert.sameValue(d[0],"prev");
assert.sameValue(d[1],"last");
assert.sameValue(a.length,n-1);
assert.sameValue(a[n-2],"replace");
assert.sameValue(Object.hasOwn(a,"9007199254740990"),false);
const copy=Array.prototype.toSpliced.call(a,0,n-2,"first");
assert.sameValue(copy.length,2);
assert.sameValue(copy[0],"first");
assert.sameValue(copy[1],"replace");
assert.sameValue(a.length,n-1);
""",
"actual_array_keeps_exotic_length_and_named_push_side_effect": """
const a=[];
a.length=4294967295;
assert.throws(RangeError,function(){Array.prototype.push.call(a,"named");});
assert.sameValue(a.length,4294967295);
assert.sameValue(a[4294967295],"named");
assert.sameValue(Object.hasOwn(a,"4294967294"),false);
""",
"backed_callable_same_receivers_for_reads_and_writes": """
function f(){}
const n=9007199254740991;
let size=n-1, log="";
Object.defineProperty(f,"length",{get:function(){
 assert.sameValue(this,f); log+="g"; return size;
},set:function(v){
 assert.sameValue(this,f);log+="s";size=v;
}});
assert.sameValue(Array.prototype.push.call(f,31),n);
assert.sameValue(Array.prototype.at.call(f,-1),31);
assert.sameValue(log,"gsg");
assert.sameValue(f[9007199254740990],31);
assert.sameValue(Array.prototype.pop.call(f),31);
assert.sameValue(size,n-1);
assert.sameValue(log,"gsggs");
""",
"early_range_failure_before_source_get_or_callback": """
const a={length:4294967296};
let observed="";
Object.defineProperty(a,"0",{get:function(){observed+="g";return 7;}});
assert.throws(RangeError,function(){Array.prototype.map.call(a,function(){observed+="m";});});
assert.throws(TypeError,function(){Array.prototype.map.call(a,null);});
assert.throws(RangeError,function(){Array.prototype.toReversed.call(a);});
const index={valueOf:function(){observed+="i";return 0;}};
assert.throws(RangeError,function(){Array.prototype.with.call(a,index,17);});
assert.sameValue(observed,"i");
""",
"negative_infinity_length_and_signed_zero_offset": """
let gets=0;
const a={length: -Infinity};
Object.defineProperty(a,"0",{get:function(){gets++;return 7;}});
assert.sameValue(Array.prototype.at.call(a,0),undefined);
assert.sameValue(Array.prototype.pop.call(a),undefined);
assert.sameValue(a.length,0);
assert.sameValue(gets,0);
a.length=0.9;
assert.sameValue(Array.prototype.includes.call(a,7),false);
a.length=1;
assert.sameValue(Array.prototype.at.call(a,-0),7);
assert.sameValue(gets,1);
""",
"abrupt_first_high_get_halts_without_scanning": """
const n=9007199254740991, a={length:n};let order="";
Object.defineProperty(a,"0",{get:function(){order+="l";return "start";}});
Object.defineProperty(a,"9007199254740990",{get:function(){
 assert.sameValue(this,a);order+="h";throw new RangeError();
},configurable:true});
assert.throws(RangeError,function(){Array.prototype.reverse.call(a);});
assert.sameValue(order,"lh");
assert.sameValue(a.length,n);
assert.sameValue(Object.hasOwn(a,"9007199254740990"),true);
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
