from pathlib import Path
import hashlib,io,json,sys
from PIL import Image
from playwright.sync_api import sync_playwright
d=Path(__file__).parent
p=Path(sys.argv[1]).resolve(strict=True)
expected="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
assert hashlib.sha256(p.read_bytes()).hexdigest()==expected
rows=[]
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(p),chromium_sandbox=True)
    for fn in ['cross.html','overhang.html']:
        src=(d/fn).read_bytes()
        for w in [611,614,615,616,617,618,619,620,639,640,641,642]:
            page=browser.new_page(viewport={"width":w,"height":100},offline=True,service_workers="block")
            seen=[];page.on("request",lambda r:seen.append(r.url))
            page.set_content(src.decode())
            state=page.evaluate("""() => { const a=document.querySelector('svg'), b=a.getBoundingClientRect(),p=a.parentNode.getBoundingClientRect(),s=getComputedStyle(a); return {svg:[b.x*64,b.y*64,b.width*64,b.height*64],parent:[p.x*64,p.y*64,p.width*64,p.height*64],clip:[s.overflowX,s.overflowY],rootRatio:devicePixelRatio} }""")
            assert state["clip"]==["hidden","hidden"] and state["rootRatio"]==1 and not seen
            crop=Image.open(io.BytesIO(page.screenshot(clip={"x":43,"y":65,"width":13,"height":14}))).convert('RGB')
            pts=[];common={}
            for y in range(crop.height):
                for x in range(crop.width):
                    q=crop.getpixel((x,y))
                    if q != (255,255,255): pts.append((x+43,y+65,q))
                    common[q]=common.get(q,0)+1
            assert common.keys()=={(255,255,255),(125,211,252)}, common
            assert len(pts)==(9 if fn=='cross.html' else 25),pts
            bound=[min(x for x,_,_ in pts),min(y for _,y,_ in pts),max(x for x,_,_ in pts)+1,max(y for _,y,_ in pts)+1]
            rows.append(dict(file=fn,html_sha=hashlib.sha256(src).hexdigest(),width=w,**state,ink_bounds=bound,ink=[(x-bound[0],y-bound[1]) for x,y,_ in pts]))
            page.close()
print(json.dumps(dict(chromium_sha256=expected,rows=rows),indent=2))
