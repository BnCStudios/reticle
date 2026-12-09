import argparse
import hashlib
import json,re
from pathlib import Path
from playwright.sync_api import sync_playwright
ap=argparse.ArgumentParser(description="Inspect the family values from the exact Bootstrap capture.")
ap.add_argument("--bootstrap-css",type=Path,required=True)
ap.add_argument("--chromium",type=Path,required=True)
a=ap.parse_args()
frozen=a.bootstrap_css.read_bytes()
assert hashlib.sha256(frozen).hexdigest()=="9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"
assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
props=[re.search(rb'--bs-'+x+rb':[^;}]+', frozen).group().decode() for x in (b"font-sans-serif",b"body-font-family")]
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True)
 page=b.new_page(offline=True)
 observed=page.evaluate(r"""(props) => {
    document.head.innerHTML='<style>:root{'+props.join(';')+'}body{font-family:var(--bs-body-font-family)}p{font-family:Fallback}p.layer{font-family:revert-layer}p.important{font-family:cursive!important}</style>';
    const mut=(s, cl)=>{let e=document.body.appendChild(document.createElement('p'));if (s) e.style.fontFamily=s;if (cl) e.className=cl;return getComputedStyle(e).fontFamily};
    const val=(v)=>{let e=document.createElement('aside');e.style.fontFamily=v;return [CSS.supports('font-family',v),e.style.fontFamily]};
    return {frozen:getComputedStyle(document.body).fontFamily,
      normalized:[
        "SYSTEM-UI, 'serif', Some/**/Multi  Name, serif, '  a,b  ', emoji",
        String.raw`s\65 rif, \31 23, 'Noto\000020 Sans', foo\,bar`,
        "Foo/*; !*/Bar",
        "serif,",
        "serif display",
        "inherit, serif",
      ].map(val),
      rollback:[mut('revert-layer'),mut(null,'layer'),mut('fantasy','important'),mut('inherit'),mut('initial')]
    };
 }""",props)
 assert observed["frozen"].count(",")==12 and observed["frozen"].startswith("system-ui, -apple-system, ")
 assert [v[0] for v in observed["normalized"]]==[True,True,True,False,False,False]
 assert observed["rollback"][0]=="Fallback" and observed["rollback"][1]==observed["frozen"] and observed["rollback"][2]=="cursive" and observed["rollback"][3]==observed["frozen"]
 print(json.dumps({"version":b.version,**observed},indent=2))
