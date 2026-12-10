import hashlib, io, json, subprocess, sys
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright
C,N,O=map(Path,sys.argv[1:])
pin="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
sha=lambda data:hashlib.sha256(data).hexdigest()
assert sha(C.read_bytes())==pin
rows=[]
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path=str(C),chromium_sandbox=True,args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
 ctx=b.new_context(offline=True,java_script_enabled=False,viewport={"width":320,"height":120})
 page,svg=ctx.new_page(),ctx.new_page()
 for w in [84,96,120,150]:
  for direction,before,after,justify in [
      ("row","margin-left:auto","","flex-end"),
      ("row","","margin-right:auto","space-evenly"),
      ("row","margin-right:auto","margin-left:auto","center"),
      ("row-reverse","margin-left:auto","","flex-end"),
  ]:
   h=f"""<!doctype html><style>body{{margin:0;background:white}}.row{{display:flex;flex-flow:{direction} wrap;justify-content:{justify};width:{w}px;background:#ddd}}.a,.b{{height:20px;flex:0 0 auto}}.a{{width:42px;background:red;{before}}}.b{{width:30px;background:blue;{after}}}</style><div class=row><div class=a></div><div class=b></div></div>"""
   page.set_content(h)
   geometry=page.evaluate("""()=>['.a','.b'].map(s=>{const r=document.querySelector(s).getBoundingClientRect();return [r.x,r.y,r.width,r.height].map(x=>Math.round(x*64))})""")
   r=subprocess.run([str(N),"snapshot","--certify-static","--fixed-first-frame","--standards-body-flow","--viewport","320","120"],input=h.encode(),capture_output=True,timeout=20)
   if r.returncode:
    rows.append({"width":w,"direction":direction,"before":before,"after":after,"geometry":geometry,"error":r.stderr.decode()});continue
   svg.set_content("<style>body{margin:0}</style>"+json.loads(r.stdout)["svg"])
   rb=Image.open(io.BytesIO(page.screenshot())).convert("RGB").tobytes()
   rn=Image.open(io.BytesIO(svg.screenshot())).convert("RGB").tobytes()
   rows.append({"width":w,"direction":direction,"before":before,"after":after,"geometry":geometry,"native_rgb":sha(rn),"chrome_rgb":sha(rb),"exact":rn==rb})
 ctx.close(); b.close()
O.write_text(json.dumps({"candidate":sha(N.read_bytes()),"pin":pin,"rows":rows},indent=2)+"\n")
print(sum(r.get("exact",False) for r in rows),len(rows),[r.get("error","pixels") for r in rows if not r.get("exact")])
assert all(r.get("exact") for r in rows)
