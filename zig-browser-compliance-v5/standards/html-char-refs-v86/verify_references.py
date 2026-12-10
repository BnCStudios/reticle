"""Exact Chromium tokenizer comparison for the browser's shared WHATWG decoder."""
from __future__ import annotations
from argparse import ArgumentParser
from hashlib import sha256
from html.parser import HTMLParser
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from collections import Counter

CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
def sha(b):return sha256(b).hexdigest()
class Dump(HTMLParser):
    def __init__(self):
        super().__init__();self.active=False;self.data=[]
    def handle_starttag(self,t,attrs):
        if t=="pre" and dict(attrs).get("id")=="result":self.active=True
    def handle_endtag(self,t):
        if t=="pre":self.active=False
    def handle_data(self,s):
        if self.active:self.data.append(s)

def main():
    p=ArgumentParser()
    for n in ('table','chromium','native','out'):p.add_argument('--'+n,type=Path,required=True)
    a=p.parse_args()
    assert sha(a.chromium.read_bytes())==CHROME
    table_raw=a.table.read_bytes(); keys=sorted(json.loads(table_raw))
    assert len(keys)==2231 and all(k.startswith("&") for k in keys)
    legacy=[k for k in keys if not k.endswith(';')]
    numeric=[f"&#{i};" for i in range(0,256)]+[f"&#x{i:x};" for i in range(0,256)]
    numeric.extend(["&#xFFFE;","&#xFFFF;","&#x1FFFF;","&#xD800;","&#xDFFF;","&#x10000;","&#x10FFFF;","&#x110000;",
                    "&#x0000000000000000000000000000000000000061ff","&#1844674407370955161601x","&#x;","&#;","&#xg;","&#-1;",
                    "&#0","&#x0","&#0x","&#010x","&#X41x","&#x0d;&#x0a;","&amp;#x80;","&ampx","&amp=", "&amp;amp;",
                    "&notit;","&unknown;","&madeUpName;","&amp;&amp","&&amp;","&lt;div&gt;"])
    rows=[(m,"named",k) for m in "dars" for k in keys]
    rows.extend((m,"legacy-boundary",k+tail) for m in "dars" for k in legacy for tail in ["!", "x", "=", "9"])
    rows.extend((m,"numeric-edge",k) for m in "dars" for k in numeric)
    src="""<!doctype html><meta charset=utf-8><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'"><pre id=result></pre><script>
    const t=document.createElement('template');
    const report=ROWS.map(([mode, ,token])=>{
        const element=mode==="r"?"title":mode==="s"?"style":"b";
        // Each token comes from the pinned table or numeric-controls above.
        if (mode==="a") {
            t.innerHTML='<b data-v="'+token+'"></b>';
            return t.content.firstChild.getAttribute("data-v");
        }
        t.innerHTML='<'+element+'>'+token+'</'+element+'>';
        return t.content.firstChild.textContent;
    });
    document.getElementById("result").textContent=JSON.stringify(report);
    </script>""".replace("ROWS",json.dumps(rows))
    with TemporaryDirectory() as td:
        d=Path(td); h=d/"probe.html";h.write_text(src)
        ref=subprocess.run([a.chromium,"--headless","--disable-background-networking","--disable-sync","--no-first-run",
            "--host-resolver-rules=MAP * ~NOTFOUND","--no-proxy-server","--dump-dom","--user-data-dir="+str(d/"profile"),h.as_uri()],check=True,capture_output=True,timeout=40)
    parser=Dump();parser.feed(ref.stdout.decode());expected=json.loads("".join(parser.data))
    # Tab framing is safe: inputs never contain literal newlines. Zig emits
    # hexadecimal UTF-8 so NUL/control-code outputs cannot corrupt framing.
    data="".join(f"{mode}\t{token}\n" for mode,_,token in rows).encode()
    result=subprocess.run([a.native],input=data,check=True,capture_output=True,timeout=30)
    actual=[bytes.fromhex(line).decode() for line in result.stdout.decode().splitlines()]
    assert len(rows)==len(actual)==len(expected)
    mismatches=[{"case":rows[i],"native":n,"chromium":c} for i,(n,c) in enumerate(zip(actual,expected)) if n!=c]
    report={"chrome_sha256":CHROME,"native_sha256":sha(a.native.read_bytes()),"table_sha256":sha(table_raw),
        "input_sha256":sha(data),"all":len(rows),"counts":dict(Counter(f"{m}:{kind}" for m,kind,_ in rows)),
        "mismatches":mismatches,"matched":len(rows)-len(mismatches)}
    a.out.write_text(json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n")
    print(report)
    assert not mismatches
if __name__=="__main__":main()
