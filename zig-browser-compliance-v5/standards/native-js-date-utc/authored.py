"""Local source-owned JS fixture controls. No fetched scripts, no altered originals."""
from contextlib import nullcontext
from hashlib import sha256
from pathlib import Path
import argparse,json,subprocess

CASES={
"numeric_timeclip_and_signed_zero": """
const max=8640000000000000;
assert.sameValue(new Date(-0.99).getTime(),0);
assert.sameValue(new Date(12.99).valueOf(),12);
assert.sameValue(new Date(-12.99).valueOf(),-12);
assert.sameValue(new Date(max).getTime(),max);
assert.sameValue(new Date(-max).valueOf(),-max);
assert.sameValue(new Date(max+1).getTime(),NaN);
assert.sameValue(new Date(-max-1).getTime(),NaN);
assert.sameValue(new Date(Infinity).getTime(),NaN);
assert.throws(RangeError,function(){new Date(max+1).toISOString();});
""",
"real_gregorian_extremes_and_weekday": """
const max=8640000000000000;
assert.sameValue(new Date(max).toISOString(),"+275760-09-13T00:00:00.000Z");
assert.sameValue(new Date(-max).toISOString(),"-271821-04-20T00:00:00.000Z");
assert.sameValue(new Date(-1).toISOString(),"1969-12-31T23:59:59.999Z");
assert.sameValue(new Date(-1).getUTCDay(),3);
assert.sameValue(new Date(-1).getUTCDate(),31);
assert.sameValue(new Date(-1).getUTCFullYear(),1969);
assert.sameValue(new Date(-1).getUTCMonth(),11);
assert.sameValue(new Date(-1).getUTCHours(),23);
assert.sameValue(new Date(-1).getUTCMinutes(),59);
assert.sameValue(new Date(-1).getUTCSeconds(),59);
assert.sameValue(new Date(-1).getUTCMilliseconds(),999);
""",
"legacy_year_mapping_normalization_and_expanded_years": """
assert.sameValue(new Date(Date.UTC(0)).toISOString(),"1900-01-01T00:00:00.000Z");
assert.sameValue(new Date(Date.UTC(99,11,31)).toISOString(),"1999-12-31T00:00:00.000Z");
assert.sameValue(new Date(Date.UTC(100,0,1)).toISOString(),"0100-01-01T00:00:00.000Z");
assert.sameValue(new Date(Date.UTC(2000,1,29,24)).toISOString(),"2000-03-01T00:00:00.000Z");
assert.sameValue(new Date(Date.UTC(1900,1,29)).toISOString(),"1900-03-01T00:00:00.000Z");
assert.sameValue(new Date(Date.UTC(2001,-1,0)).toISOString(),"2000-11-30T00:00:00.000Z");
assert.sameValue(new Date(Date.UTC(10000,0,1)).toISOString(),"+010000-01-01T00:00:00.000Z");
assert.sameValue(new Date(Date.UTC(-1,0,1)).toISOString(),"-000001-01-01T00:00:00.000Z");
""",
"default_primitive_hint_and_numeric_abrupt_completion": """
let log="";
const input={};
Object.defineProperty(input,Symbol.toPrimitive,{value:function(hint){
 log+=hint;return 14;
}});
assert.sameValue(new Date(input).getTime(),14);
assert.sameValue(log,"default");
assert.throws(TypeError,function(){new Date(2n);});
assert.throws(TypeError,function(){new Date(Symbol("t"));});
assert.throws(TypeError,function(){Date.UTC(2n);});
assert.throws(TypeError,function(){Date.UTC(2025,Symbol("month"));});
assert.sameValue(Date.UTC(undefined,0,1),NaN);
""",
"copy_uses_true_internal_slot_before_coercion": """
const old=new Date(17);
Object.defineProperty(old,Symbol.toPrimitive,{value:function(){throw new RangeError();}});
const fresh=new Date(old);
assert.sameValue(fresh===old,false);
assert.sameValue(fresh.getTime(),17);
old.setTime(99);
assert.sameValue(fresh.getTime(),17);
assert.sameValue(Object.prototype.toString.call(fresh),"[object Date]");
assert.sameValue(fresh instanceof Date,true);
assert.sameValue(Object.getPrototypeOf(fresh),Date.prototype);
""",
"date_tag_and_brand_are_not_the_prototype_chain": """
const fake=Object.create(Date.prototype);
const real=new Date(13);
assert.sameValue(fake instanceof Date,true);
assert.throws(TypeError,function(){Date.prototype.getTime.call(fake);});
assert.throws(TypeError,function(){Date.prototype.getTime.call(Date.prototype);});
Object.setPrototypeOf(real,null);
assert.sameValue(real instanceof Date,false);
assert.sameValue(Date.prototype.getTime.call(real),13);
assert.sameValue(Object.prototype.toString.call(real),"[object Date]");
""",
"utc_setters_snapshot_before_reentrant_argument_coercion": """
const d=new Date(Date.UTC(2020,1,29,6,20,25,100));
let seen="";
const hour={valueOf:function(){seen+="h";d.setTime(0);return 7;}};
const minute={valueOf:function(){seen+="m";return 58;}};
const value=d.setUTCHours(hour,minute);
assert.sameValue(seen,"hm");
assert.sameValue(value,Date.UTC(2020,1,29,7,58,25,100));
assert.sameValue(d.toISOString(),"2020-02-29T07:58:25.100Z");
assert.sameValue(d.setUTCSeconds(61,500),Date.UTC(2020,1,29,7,59,1,500));
assert.sameValue(d.setUTCMilliseconds(-1),Date.UTC(2020,1,29,7,59,0,999));
""",
"invalid_setters_coerce_and_year_setter_can_recover": """
const a=new Date(NaN);
let log="";
const observed={valueOf:function(){log+="x";a.setTime(34);return 21;}};
assert.sameValue(a.setUTCMinutes(observed),NaN);
assert.sameValue(log,"x");
assert.sameValue(a.getTime(),34);
const b=new Date(NaN);
assert.sameValue(b.setUTCFullYear(2000,1,29),Date.UTC(2000,1,29));
assert.sameValue(b.toISOString(),"2000-02-29T00:00:00.000Z");
assert.sameValue(b.setUTCDate(undefined),NaN);
assert.sameValue(b.getUTCDate(),NaN);
""",
"brand_is_checked_before_argument_primitive_read": """
let reads=0;
const bad={valueOf:function(){reads++;throw new RangeError();}};
assert.throws(TypeError,function(){Date.prototype.setTime.call({},bad);});
assert.throws(TypeError,function(){Date.prototype.setUTCHours.call(Date.prototype,bad);});
assert.sameValue(reads,0);
const d=new Date(19);
assert.throws(RangeError,function(){d.setUTCDate(bad);});
assert.sameValue(reads,1);
assert.sameValue(d.getTime(),19);
""",
"utc_ieee_operations_and_make_day_fence": """
assert.sameValue(Date.UTC(1970,0,1,80063993375,29,1,-288230376151711740),29312);
assert.sameValue(Date.UTC(1970,0,213503982336,0,0,0,-18446744073709552000),34447360);
assert.sameValue(Date.UTC(2020,0,1,Infinity),NaN);
assert.sameValue(Date.UTC(2020,-Infinity,1),NaN);
assert.sameValue(Date.UTC(2020,0,NaN),NaN);
assert.sameValue(Date.UTC(1000000,0,-364523057),-7430400000);
assert.sameValue(Date.UTC(1000001,0,-364523057),NaN);
assert.sameValue(Date.UTC(1970,10000000,-304369791),-90201600000);
assert.sameValue(Date.UTC(1970,10000001,-304369791),NaN);
assert.sameValue(Date.UTC(275760,9,1,0,0,0,-2592000000),8639998963200000);
""",
"same_realm_date_newtarget_order_and_real_datebrand": """
function Carrier(){throw new RangeError();}
let log="";
const newTarget=Carrier.bind(null);
const p={};
Object.defineProperty(newTarget,"prototype",{get:function(){assert.sameValue(this,newTarget);log+="p";return p;}});
const arg={valueOf:function(){log+="v";return 76;}};
const d=Reflect.construct(Date,[arg],newTarget);
assert.sameValue(log,"vp");
assert.sameValue(Object.getPrototypeOf(d),p);
assert.sameValue(d instanceof Date,false);
assert.sameValue(Date.prototype.getTime.call(d),76);
assert.sameValue(Object.prototype.toString.call(d),"[object Date]");
""",
"date_conversion_is_distinct_from_ambient_display_time": """
const bad=new Date(undefined);
assert.sameValue(bad.toString(),"Invalid Date");
assert.sameValue(Number(new Date(13)),13);
const d=new Date(7);
assert.sameValue(d[Symbol.toPrimitive]("number"),7);
assert.throws(TypeError,function(){d[Symbol.toPrimitive]("unrecognized");});
assert.throws(TypeError,function(){Date.prototype.toString.call({});});
""",
"ordinary_descriptor_on_genuinely_branded_object": """
const flags={};
const d=new Date(0);
Object.defineProperty(d,"label",{enumerable:true,configurable:true,value:"epoch"});
assert.sameValue(d.label,"epoch");
assert.sameValue(Object.getOwnPropertyDescriptor(d,"label").configurable,true);
assert.sameValue(Object.keys(d)[0],"label");
assert.sameValue(d.getTime(),0);
assert.sameValue(Reflect.ownKeys(d).length,1);
assert.sameValue(Object.getOwnPropertyDescriptor(Date.prototype,"valueOf").enumerable,false);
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
