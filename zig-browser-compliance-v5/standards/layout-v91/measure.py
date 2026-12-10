from pathlib import Path
import hashlib,json,sys
from playwright.sync_api import sync_playwright
p=Path(sys.argv[1]); C=Path(sys.argv[2])
assert hashlib.sha256(C.read_bytes()).hexdigest()=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
base="https://getbootstrap.com"
doc="/docs/5.3/examples/dashboard/"
manifest={
 doc:("new-dashboard.html","text/html","d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"),
 "/docs/5.3/dist/css/bootstrap.min.css":("bootstrap.min.css","text/css","9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"),
 doc+"dashboard.css":("dashboard.css","text/css","36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d"),
}
routes={}
for path,(name,mime,want) in manifest.items():
 content=(p/name).read_bytes(); assert hashlib.sha256(content).hexdigest()==want
 routes[base+path]=(mime,content)
selectors=["header","header>.navbar-brand",".container-fluid",".container-fluid>.row",".container-fluid>.row>.sidebar",".container-fluid>.row>main", "main table", "main tr:first-child th:first-child", "header svg", "main svg"]
dimensions=["display","position","width","height","paddingLeft","paddingRight","marginLeft","marginRight","marginTop","flexGrow","flexShrink","flexBasis","flexWrap","borderBox","overflowX","visibility","zIndex"]
output=[]
with sync_playwright() as s:
 b=s.chromium.launch(executable_path=str(C),chromium_sandbox=True,args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
 for width in [375,575,576,767,768,991,992,1199,1200,1280,1399,1400,1600]:
  seen=[]
  def route(q):
   if q.request.url not in routes:
    return q.abort()
   seen.append(q.request.url)
   mime,payload=routes[q.request.url]
   q.fulfill(status=200,content_type=mime,body=payload)
  ctx=b.new_context(offline=True,java_script_enabled=False,viewport={"width":width,"height":800},device_scale_factor=1)
  ctx.route("**/*",route)
  page=ctx.new_page()
  response=page.goto(base+doc,wait_until="load")
  assert response.ok and sorted(seen)==sorted(routes)
  obs=page.evaluate("""([selectors,keys])=>{
    function node(selector){
      const el=document.querySelector(selector);
      if(!el)return null;
      const r=el.getBoundingClientRect(), s=getComputedStyle(el);
      return {rect_px64:[r.x,r.y,r.width,r.height].map(x=>Math.round(x*64)),fields:Object.fromEntries(keys.filter(k=>k in s).map(k=>[k,s[k]])),childElements:el.children.length};
    }
    return {height:document.documentElement.scrollHeight,rows:document.querySelectorAll("main tbody tr").length,svgUse:document.querySelectorAll("use").length,boxes:Object.fromEntries(selectors.map(sel=>[sel,node(sel)]))};
  }""",[selectors,dimensions])
  output.append(dict(viewport=[width,800],**obs))
  ctx.close()
 b.close()
json.dump({"scope":"Archived exact HTML and two linked stylesheets, scripts off; pinned Chromium only. Not a Zig score.", "profiles":output},sys.stdout,indent=2)
