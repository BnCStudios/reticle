from pathlib import Path
import hashlib,json,subprocess,tempfile
from xml.etree import ElementTree as ET
from PIL import Image
d=Path(__file__).parent
s=json.loads((d/'chromium.json').read_bytes())
oracle={(r["file"],r["width"]):r for r in s["rows"]}
even=[]
for line in (d/'frame.log').read_text().splitlines():
    if 'PLACED-CLIP ' not in line: continue
    file,width,payload=line.split('PLACED-CLIP ',1)[1].split(' ',2)
    width=int(width); expected=oracle[(file,width)]
    assert hashlib.sha256((d/file).read_bytes()).hexdigest()==expected['html_sha']
    row=json.loads(payload); svg=row['svg']; root=ET.fromstring(svg)
    ns="{http://www.w3.org/2000/svg}"
    clip=root.findall(f".//{ns}clipPath")
    exact=[x for x in clip if x.get('id','').startswith('inline-root-host-')]
    assert len(exact)==1
    bounds=expected['ink_bounds']
    assert [int(exact[0][0].get(k)) for k in ["x","y","width","height"]]==[bounds[0],bounds[1],bounds[2]-bounds[0],bounds[3]-bounds[1]]
    assert root.find(f".//{ns}g[@clip-path='url(#{exact[0].get('id')})']") is not None
    with tempfile.TemporaryDirectory(prefix='raster.',dir=d) as tmp:
        svgpath=Path(tmp)/'native.svg'; svgpath.write_text(svg)
        png=Path(tmp)/'native.png'
        subprocess.check_call(['/usr/bin/inkscape',str(svgpath),'--batch-process','--export-area-page','--export-type=png',f'--export-filename={png}'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        image=Image.open(png).convert('RGB')
        assert image.size==(width,100)
        crop=image.crop((43,65,56,79))
        points=[]
        for y in range(crop.height):
            for x in range(crop.width):
                ink=crop.getpixel((x,y))
                if ink!=(255,255,255):
                    assert ink==(125,211,252),(file,width,x,y,ink)
                    points.append([x+43-bounds[0],y+65-bounds[1]])
        assert points==expected['ink'],(file,width,points,expected['ink'])
        even.append(dict(file=file,width=width,ink_count=len(points),ink_bounds=bounds,native_crop_rgb_sha256=hashlib.sha256(crop.tobytes()).hexdigest(),native_svg_sha256=hashlib.sha256(svg.encode()).hexdigest()))
assert len(even)==len(oracle)==24
print(json.dumps(dict(match=24,pixels_per_crop=182,result=even),indent=2))
