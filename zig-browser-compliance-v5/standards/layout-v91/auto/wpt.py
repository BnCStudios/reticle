from pathlib import Path
import hashlib,io,json,subprocess,sys
from PIL import Image
from playwright.sync_api import sync_playwright
c,wpt,base,native,out=map(Path,sys.argv[1:])
files=['css/css-flexbox/flexbox-margin-auto-horiz-001.xhtml','css/css-flexbox/flexbox-margin-auto-horiz-001-ref.xhtml']
h=lambda b:hashlib.sha256(b).hexdigest()
assert h(c.read_bytes())=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
d={p:(wpt/p).read_bytes() for p in files}
assert b'<link rel="match" href="flexbox-margin-auto-horiz-001-ref.xhtml"/>' in d[files[0]]
r={}
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path=str(c),chromium_sandbox=True,args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
 ctx=b.new_context(offline=True,java_script_enabled=False,viewport={"width":800,"height":600})
 def png(p): return h(Image.open(io.BytesIO(p.screenshot())).convert("RGB").tobytes())
 for f,data in d.items():
  chrom=ctx.new_page()
  url='https://wpt.test/'+f
  chrom.route(url,lambda q: q.fulfill(status=200,content_type="application/xhtml+xml",body=data))
  assert chrom.goto(url,wait_until="load").ok
  info={"source":h(data),"chromium_rgb":png(chrom),"native":{}}
  for label,binary in (("base",base),("candidate",native)):
   res=subprocess.run([str(binary),"snapshot","--certify-static","--standards-body-flow","--static-xhtml","--viewport","800","600"],input=data,capture_output=True,timeout=20)
   if res.returncode:
    assert not res.stdout;info["native"][label]={"error":res.stderr.decode().splitlines()[0]};continue
   svg=ctx.new_page(); svg.set_content("<style>body{margin:0}</style>"+json.loads(res.stdout)["svg"])
   info["native"][label]={"rgb":png(svg)}
  r[f]=info
 b.close()
out.write_text(json.dumps(r,indent=2)+"\n")
print(json.dumps(r))
hashes=[r[f]["chromium_rgb"] for f in files]+[r[f]["native"]["candidate"].get("rgb") for f in files]
print("credit",len(set(hashes))==1 and None not in hashes)
