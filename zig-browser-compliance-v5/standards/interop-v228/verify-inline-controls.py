"""Check actual line height, following flow, and out-of-scope refusal."""
import hashlib,json,subprocess,sys,xml.etree.ElementTree as ET
from pathlib import Path
from playwright.sync_api import sync_playwright
wpt, native, ch=map(Path,sys.argv[1:4])
sha=lambda b:hashlib.sha256(b).hexdigest()
assert sha(ch.read_bytes())=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
rel="css/CSS2/tables/height-width-inline-table-001.xht"
raw=(wpt/rel).read_bytes()
flags=["snapshot","--certify-static","--standards-body-flow","--static-xhtml","--viewport","800","600",
       "--font-regular","/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
       "--font-bold","/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"]
style=b'<style type="text/css">body{font:16px/24px "Noto Sans";} .marker{width:12px;height:7px;background-color:blue;}</style>'
positive=raw.replace(b"</head>", style+b"</head>").replace(b"</body>",b'<div class="marker"></div></body>')
short=positive.replace(b"border: green solid 25px;", b"border: green solid 1px;").replace(b"height: 50px;",b"height: 3px;")
def native_result(source):
   z=subprocess.run([str(native),*flags],input=source,capture_output=True,timeout=35)
   return z,{"sha256":sha(source),"exit":z.returncode,"bytes":len(z.stdout),"stderr":z.stderr.decode().strip()}
out={}
with sync_playwright() as pw,pw.chromium.launch(executable_path=str(ch.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 for name,source in (("following_block",positive),("short_atom",short)):
  with b.new_context(offline=True,service_workers="block",viewport={"width":800,"height":600}) as cx:
   cx.route("**/*",lambda r:r.fulfill(status=200,content_type="application/xhtml+xml",body=source) if r.request.url=="https://wpt.invalid/case.xht" else r.abort())
   page=cx.new_page()
   assert page.goto("https://wpt.invalid/case.xht").ok
   page.evaluate("()=>document.fonts.ready.then(()=>true)")
   ref=page.evaluate("""()=>[document.querySelector('#overlapping-green-test'),document.querySelector('.marker')].map(e=>{const r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height]})""")
   run, row=native_result(source)
   assert run.returncode==0 and run.stdout,(name,row)
   j=json.loads(run.stdout)
   el=ET.fromstring(j["svg"])
   def box(colors):
      q=[x for x in el.iter("{http://www.w3.org/2000/svg}rect") if x.get("fill") in colors]
      if len(q)!=1: return None
      return [float(q[0].attrib[k]) for k in ("x","y","width","height")]
   act=[box(("#008000",)),box(("#0000ff",))]
   out[name]={**row,"native":act,"chromium":ref,"match":act==ref,"actions":j["actions"]}
for name,source in (
  ("adjacent_inline",raw.replace(b'<div id="overlapping-green-test"></div>',b'<span>inline</span><div id="overlapping-green-test"></div>')),
  ("nonempty",raw.replace(b'"overlapping-green-test"></div>',b'"overlapping-green-test">occupied</div>')),
  ("collapsed",raw.replace(b"border-collapse: separate;",b"border-collapse: collapse;")),
  ("margin",raw.replace(b"border-collapse: separate;",b"border-collapse: separate; margin-left: 1px;")),
  ("explicit_center",raw.replace(b"</head>",b'<style type="text/css">body{text-align:center;}</style></head>')),
):
 run, row=native_result(source)
 assert run.returncode!=0 and not run.stdout, (name,row)
 out[name]=row
print(json.dumps(out,indent=2))
assert out["following_block"]["match"] and out["short_atom"]["match"],out
