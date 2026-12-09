"""Real Chromium versus the pure Zig CSS intake on exact declared box observations."""
from __future__ import annotations
import argparse
from collections import Counter
from dataclasses import dataclass
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from chromium_gate import chromium_identity
from css_reference import Output

WIDTH, HEIGHT = 640, 480
BASE = "button{color:#182634;background-color:#ddeeff}"
COMMON = """html{overflow:hidden}body{margin:8px}
button{appearance:none;display:block;box-sizing:content-box;min-width:0;
font:16px/16px monospace;margin:0;padding:4px;border:0 solid;
text-align:left;align-items:normal;}
"""
# The compositor is a column of block boxes with a constant 6 px gap and no
# margin collapse. This reset is an explicit browser-side test assumption.
COMPOSITOR = COMMON + "body{display:flex;flex-direction:column;gap:6px}button{flex:none}"
BLOCK = COMMON + "button{width:fit-content}"

@dataclass(frozen=True)
class Case:
    id: str
    feature: str
    mode: str
    rules: str
    body: str

    def native_source(self):
        return "<style>" + BASE + self.rules + "</style>" + self.body

    def browser_source(self):
        reset = COMPOSITOR if self.mode == "compositor" else BLOCK
        return "<!doctype html><meta charset=utf-8><style>" + reset + "</style>" + self.native_source()

def cases():
    A = "<button>A</button>"
    AB = "<button class=one>A</button><button class=two>B</button>"
    rows = [
        ("default stretched box","",A),
        ("column gap and visible order","",AB),
        ("authored content width and height","button{width:120px;height:40px}",A),
        ("explicit content box with asymmetric padding","button{box-sizing:content-box;width:124px;height:19px;padding:1px 9px 3px 7px}",A),
        ("border box with asymmetric padding","button{box-sizing:border-box;width:120px;height:39px;padding:1px 7px 9px 3px}",A),
        ("solid border contributes to content box","button{width:111px;height:40px;border-width:3px;border-color:#006633}",A),
        ("solid border inside border box","button{box-sizing:border-box;width:118px;height:46px;border-width:4px;border-color:#2244cc}",A),
        ("margin and explicit width on independent boxes",".one{width:100px;margin:3px 7px 5px 11px}.two{width:102px;margin:2px 4px 9px 13px}",AB),
        ("margin and automatic width",".one{margin:2px 3px 5px 7px}.two{margin:11px 13px 17px 19px}",AB),
        ("negative margin with a legitimate CSS box","button{width:120px;height:24px;margin-left:-3px}",A),
        ("fractional CSS pixel dimensions","button{width:111.5px;height:28.25px}",A),
        ("percentage CSS width","button{width:50%;height:26px}",A),
        ("computed author color and background","button{color:#306792;background-color:#cceeff}",A),
        ("style specificity isolates controls",".one{color:#3a1355}.two{background-color:#23a2b0}",AB),
        ("inline stylesheet priority",".one{color:#cc2244}",'<button class=one style="color:#123456">A</button>'),
        ("first button display none",".one{display:none}.two{width:150px}",AB),
        ("last button display none",".two{display:none}.one{width:145px}",AB),
        ("both buttons display none","button{display:none}",AB),
        ("media matches exact width","@media(min-width:640px){.one{background-color:#99bbdd;width:100px}}",AB),
        ("media does not match larger threshold","@media(min-width:641px){.two{display:none}}",AB),
        ("explicit heights and reset column overflow","button{width:110px;height:300px}",AB),
        ("width fits compositor exactly","button{width:616px;padding-left:4px;padding-right:4px}",A),
    ]
    out = [Case(f"CSS-G{i:03}",n,"compositor",r,b) for i,(n,r,b) in enumerate(rows,1)]
    out.append(Case("CSS-G023","ordinary block flow without compositor gap","block","button{width:130px;height:24px}",AB))
    out.append(Case("CSS-G024","ordinary block flow without compositor gap, varied dimensions","block",".one{width:140px;height:30px}.two{width:110px;height:22px}",AB))
    assert len({(r.mode,r.rules,r.body) for r in out})==len(out)==24
    return out

PAGE = r"""
const rgba = v => {
  const m = /^rgba?\((\d+), (\d+), (\d+)(?:, ([\d.]+))?\)$/.exec(v);
  if(!m || (m[4] && !['0','1'].includes(m[4]))) throw new Error('unhandled color: '+v);
  return m[4]==='0' ? null : m.slice(1,4).map(Number);
};
function observe(frame,id) {
  const w=frame.contentWindow, d=frame.contentDocument;
  const boxes=[...d.querySelectorAll('button')].map(e=>{
    const s=w.getComputedStyle(e), r=e.getBoundingClientRect();
    return {text:e.textContent, display:s.display, rect:{x:r.x,y:r.y,width:r.width,height:r.height},
      color:rgba(s.color), background_color:rgba(s.backgroundColor),
      border_width:parseFloat(s.borderTopWidth), border_color:rgba(s.borderTopColor)};
  });
  return {id,viewport:[w.innerWidth,w.innerHeight],boxes};
}
const results=new Map();
for (const [id,markup] of inputs) {
  const frame=document.createElement('iframe');
  frame.width=640; frame.height=480; frame.style.border='0';
  frame.onload=()=>{
    try { results.set(id,observe(frame,id)); }
    catch(error) { results.set(id,{id, error:String(error)}); }
    if(results.size===inputs.length) {
       document.getElementById('css-result').textContent=JSON.stringify(inputs.map(([i])=>results.get(i)));
    }
  };
  frame.srcdoc=markup; document.body.append(frame);
}
"""

def page_text(inventory):
    safe=json.dumps([(c.id,c.browser_source()) for c in inventory],ensure_ascii=True).replace("<", "\\u003c")
    return '<!doctype html><meta charset="utf-8"><body><pre id="css-result"></pre><script>const inputs='+safe+';\n'+PAGE+'</script>'

def reference(exe, inventory):
    with TemporaryDirectory(prefix="zig-css-geometry-") as tmp:
        root=Path(tmp)
        page=root/"fixtures.html"
        page.write_text(page_text(inventory), encoding="utf-8")
        p=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
                          "--no-first-run","--no-default-browser-check","--disable-sync",
                          f"--user-data-dir={root/'profile'}",page.as_uri()],
                         capture_output=True,check=True,encoding="utf-8",timeout=45)
    out=Output()
    out.feed(p.stdout)
    rows=json.loads(out.data)
    if not isinstance(rows,list) or [r["id"] for r in rows] != [c.id for c in inventory]:
        raise ValueError("Incomplete or misordered Chromium geometry data")
    return rows

def native(zig,case):
    p=subprocess.run([str(zig),"snapshot"],input=case.native_source().encode(),capture_output=True,timeout=5)
    if p.returncode:
        return {"rejected":p.stderr.decode(errors="replace").strip()[:300],"exit":p.returncode}
    if p.stderr or len(p.stdout)>2_000_000:
        raise ValueError("Unexpected Zig output")
    doc=json.loads(p.stdout)
    if doc.get("schema")!="zig-css-intake/1":
        raise ValueError("Unexpected Zig CSS schema")
    def rgb(c):
        return [c[k] for k in "rgb"] if c is not None else None
    return [{"text":entry["text"], "rect": b["geometry"]["rect"], "color":rgb(b["color"]),
             "background_color":rgb(b["background_color"]), "border_width":b["border_width"],
             "border_color":rgb(b["border_color"]) if b["border_width"] else None}
            for entry in doc["boxes"] if (b:=entry["box"])["control"]]

def projected(chrome):
    # Only compare represented native control boxes. Keep full raw browser
    # observations (including display and disabled border color) in the report.
    return [{"text":b["text"],"rect":b["rect"],"color":b["color"],
             "background_color":b["background_color"],"border_width":b["border_width"],
             "border_color":b["border_color"] if b["border_width"] else None}
            for b in chrome["boxes"] if b["display"]!="none"]

ERRORS=(OSError, TypeError, ValueError, KeyError, subprocess.SubprocessError)

def compare(chromium,zig,expected):
    inventory=cases()
    identity=None
    try:
        path,version,digest=chromium_identity(chromium, expected)
        identity={"version":version,"launcher_sha256":digest}
        refs=reference(path,inventory)
    except ERRORS as e:
        refs=[{"error":str(e)[:320]} for _ in inventory]
    rows=[]
    for c,b in zip(inventory,refs,strict=True):
        row={"id":c.id,"feature":c.feature,"mode":c.mode,"viewport":[WIDTH,HEIGHT],
             "native_source":c.native_source(),"chromium_source":c.browser_source(),"chromium":b}
        try:
            if "error" in b:
                raise ValueError(b["error"])
            if b["viewport"] != [WIDTH,HEIGHT]:
                raise ValueError("Measured Chromium fixture viewport was not 640x480")
            expected=projected(b)
            actual=native(zig,c)
            row.update(zig=actual,status="pass" if expected==actual else "fail")
        except ERRORS as e:
            row.update(status="not_run",reason=str(e)[:320])
        rows.append(row)
    count=Counter(r["status"] for r in rows)
    return {"suite":"Chromium-paired CSS box geometry v7","scope":"exact visible control rectangle and authored CSS colors/border width; see explicit browser reset",
            "browser":identity,"counts":{k:count[k] for k in ("pass","fail","not_run")},"cases":rows}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--zig",type=Path,required=True)
    p.add_argument("--expected-version",default="158.0.8127.107")
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    report=compare(a.chromium,a.zig.resolve(),a.expected_version)
    a.output.write_text(json.dumps(report,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print(report["counts"])
    return 2 if report["counts"]["not_run"] else int(report["counts"]["fail"]!=0)

if __name__=="__main__":
    raise SystemExit(main())
