"""Local source-owned JS fixture controls. No fetched scripts, no altered originals."""
from contextlib import nullcontext
from hashlib import sha256
from pathlib import Path
import argparse,json,subprocess

CASES={
"date_only_and_reduced_date_time_are_utc": """
assert.sameValue(Date.parse("1970"),0);
assert.sameValue(Date.parse("1970-01"),0);
assert.sameValue(Date.parse("1970-01-01"),0);
assert.sameValue(Date.parse("1970T00:01Z"),60000);
assert.sameValue(Date.parse("1970-01T00:01Z"),60000);
assert.sameValue(Date.parse("1970-01-01T00:01:02Z"),62000);
assert.sameValue(Date.parse("1970-01-01T00:01:02.003Z"),62003);
assert.sameValue(Date.parse(1970),0);
assert.sameValue(new Date(1970).getTime(),1970);
""",
"ordinary_strings_and_static_parse_share_instant": """
const source="2024-02-29T23:30:10.005-02:15";
const v=Date.parse(source);
const d=new Date(source);
assert.sameValue(d.getTime(),v);
assert.sameValue(d.toISOString(),"2024-03-01T01:45:10.005Z");
assert.sameValue(Date.parse(d.toISOString()),v);
assert.sameValue(Date.parse("1970-01-01T00:00+23:59"),-86340000);
assert.sameValue(Date.parse("1970-01-01T00:00-23:59"),86340000);
assert.sameValue(Date.parse("1970-01-01T00:00-00:00"),0);
""",
"offset_applied_before_both_clip_fences": """
const max=8640000000000000;
assert.sameValue(Date.parse("+275760-09-13T23:59+23:59"),max);
assert.sameValue(Date.parse("+275760-09-13T23:59:00.001+23:59"),NaN);
assert.sameValue(Date.parse("-271821-04-19T00:01-23:59"),-max);
assert.sameValue(Date.parse("-271821-04-19T00:00:59.999-23:59"),NaN);
assert.sameValue(new Date("-271821-04-19T00:01-23:59").toISOString(),"-271821-04-20T00:00:00.000Z");
assert.sameValue(Date.parse("+275760-09-14"),NaN);
assert.sameValue(Date.parse("+275760-09-13"),max);
""",
"midnight_roll_and_well_formed_invalid_values": """
assert.sameValue(Date.parse("2000-02-29T24:00Z"),951868800000);
assert.sameValue(Date.parse("2000-02-29T24:00:00.000Z"),951868800000);
assert.sameValue(new Date("2020-02-30").toISOString(),"2020-03-01T00:00:00.000Z");
assert.sameValue(new Date("2000-02-29T24:00:00.001Z").getTime(),NaN);
assert.sameValue(Date.parse("2020-02-32T00:00Z"),NaN);
assert.sameValue(Date.parse("2020-01-01T23:59:60Z"),NaN);
assert.sameValue(Date.parse("1970-01-01T00:00+24:00"),NaN);
assert.sameValue(Date.parse("1970-01-01T00:00+00:60"),NaN);
assert.throws(RangeError,function(){new Date("2020-02-32T00:00Z").toISOString();});
""",
"expanded_years_without_utc_constructor_1900_mapping": """
assert.sameValue(new Date("0000-01-01").toISOString(),"0000-01-01T00:00:00.000Z");
assert.sameValue(new Date("+000000").toISOString(),"0000-01-01T00:00:00.000Z");
assert.sameValue(new Date("-000001").toISOString(),"-000001-01-01T00:00:00.000Z");
assert.sameValue(new Date("0099-02").getUTCFullYear(),99);
assert.sameValue(Date.parse("-000000-01-01T00:00Z"),NaN);
assert.sameValue(Date.parse("-000000-03-31T00:00"),NaN);
""",
"parse_coercion_uses_string_hint_constructor_default": """
let log="";
const value={};
Object.defineProperty(value,Symbol.toPrimitive,{value:function(hint){
 log+=hint+";";return "1970-01-02";
}});
assert.sameValue(Date.parse(value),86400000);
assert.sameValue(new Date(value).getTime(),86400000);
assert.sameValue(log,"string;default;");
const abrupt={toString:function(){throw new RangeError();}};
assert.throws(RangeError,function(){Date.parse(abrupt);});
assert.throws(TypeError,function(){Date.parse(Symbol("s"));});
const hook = Date.parse;
assert.sameValue(hook.call(null,"1970"),0);
""",
"ordinary_shape_does_not_put_parse_on_date_prototype": """
assert.sameValue(Date.parse.name,"parse");
assert.sameValue(Date.parse.length,1);
const desc=Object.getOwnPropertyDescriptor(Date,"parse");
assert.sameValue(desc.configurable,true);
assert.sameValue(desc.writable,true);
assert.sameValue(desc.enumerable,false);
assert.sameValue(Date.prototype.parse,undefined);
assert.throws(TypeError,function(){new Date.parse("1970");});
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
   with browser.new_context(offline=True,service_workers="block",timezone_id="America/Los_Angeles") as ctx:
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
