"""Compare the complete vendored named-reference catalog in two contexts."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from chrome_output import parse_pre
from chromium_gate import chromium_identity

TABLE=Path(__file__).resolve().parent.parent/"zig-browser-html-oracle-v6/src/text_named.zig"
EXTRA=["&amp=", "&notit;", "&amp!", "&notinn;", "&#65", "&#x41Z", "&#x;", "&#0;",
       "&#128;", "&#x81;", "&#X110000;", "&#55296;", "&#99999999999999999;", "&#x13;", "\r\nfoo\rbar"]

def inventory():
    names=["&"+x for x in re.findall(r'\.name = "([A-Za-z0-9]+;?)"',TABLE.read_text())]
    if len(names)!=2231 or len(set(names))!=len(names):
        raise ValueError("Unexpected WHATWG named reference table.")
    return names,names+EXTRA

def chromium(exe, items):
    script=json.dumps(items,ensure_ascii=True).replace("<","\\u003c")
    html='''<!doctype html><meta charset=utf-8><pre id="result"></pre><script>
const tests = '''+script+''';
const parser=new DOMParser();
document.getElementById('result').textContent=JSON.stringify(tests.map(s=>{
  const n=parser.parseFromString('<p id=p data-v="'+s+'">'+s+'</p>','text/html').getElementById('p');
  return [n.textContent,n.getAttribute('data-v')];
}));
</script>'''
    with TemporaryDirectory(prefix="zig-entities-") as td:
        root=Path(td); page=root/"refs.html"; page.write_text(html,encoding="utf-8")
        p=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
                          "--no-first-run","--disable-sync",f"--user-data-dir={root/'profile'}",page.as_uri()],
                         capture_output=True,check=True,timeout=40,encoding="utf-8")
    return json.loads(parse_pre(p.stdout,"result"))

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--probe",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    browser,version,digest=chromium_identity(a.chromium,"158.0.8127.107")
    names,cases=inventory()
    native=json.loads(subprocess.run([str(a.probe.resolve())],input=json.dumps(cases).encode(),
                                      capture_output=True,check=True,timeout=10).stdout)
    ref=chromium(browser,cases)
    for result in (native,ref):
        if len(result)!=len(cases) or any(len(pair)!=2 or any(not isinstance(v,str) for v in pair) for pair in result):
            raise ValueError("Incomplete native or Chromium entity report")
    diff=[{"input":fixture,"context":mode,"zig":actual[i],"chromium":expected[i]}
          for fixture,actual,expected in zip(cases,native,ref,strict=True)
          for i,mode in enumerate(("data","attribute")) if actual[i]!=expected[i]]
    result={"schema":1,"chromium":{"version":version,"launcher_sha256":digest},
            "scope":"All vendored whole named spellings in data and quoted attribute contexts, plus 15 boundary inputs. Not complete tokenizer conformance.",
            "whatwg_entities_source_sha256":"d741d877ac77c4194c4ad526b5b4a19aef8dfe411ab840a466891cdbb9f362e6",
            "named_spellings":len(names),"paired_observations":len(cases)*2,
            "equal":len(cases)*2-len(diff),"different":len(diff),"not_run":0,"differences":diff}
    a.output.write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print(result)
    return int(bool(diff))

if __name__=="__main__":
    raise SystemExit(main())
