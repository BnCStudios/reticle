from pathlib import Path
from PIL import Image
import hashlib,io,json,sys
from playwright.sync_api import sync_playwright
d=Path(__file__).parent
ch=Path(sys.argv[1]).resolve(strict=True)
expected='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert hashlib.sha256(ch.read_bytes()).hexdigest()==expected
rows=[]
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=str(ch),chromium_sandbox=True)
    for file in ('ink20.html','accent80.html','red-blue.html','blue-red.html'):
        src=(d/file).read_bytes()
        p=b.new_page(viewport={'width':640,'height':100},offline=True,service_workers='block')
        seen=[];p.on('request',lambda r:seen.append(r.url))
        p.set_content(src.decode())
        a=p.evaluate("""() => {const e=document.querySelector('svg'),s=getComputedStyle(e),p=e.getBoundingClientRect();return {fill:s.fill,overflowX:s.overflowX,overflowY:s.overflowY,box:[p.x,p.y,p.width,p.height].map(x=>x*64)}}""")
        assert not seen and a['box']==[3008,4538,320,320] and a['overflowX']==a['overflowY']=='hidden'
        im=Image.open(io.BytesIO(p.screenshot())).convert('RGB')
        crop=im.crop((43,65,56,79))
        ink=[(x+43,y+65,crop.getpixel((x,y))) for y in range(crop.height) for x in range(crop.width) if crop.getpixel((x,y))!=(255,255,255)]
        assert len(ink)==25 and all(47<=x<52 and 71<=y<76 for x,y,_ in ink)
        shades={c for _,_,c in ink}
        assert len(shades)==(2 if file=='red-blue.html' else 1)
        rows.append(dict(file=file,html_sha256=hashlib.sha256(src).hexdigest(),state=a,ink_pixels=len(ink),observed_rgb=sorted(shades),crop_sha256=hashlib.sha256(crop.tobytes()).hexdigest()))
        p.close()
print(json.dumps(dict(chromium_sha256=expected,rows=rows),indent=2))
