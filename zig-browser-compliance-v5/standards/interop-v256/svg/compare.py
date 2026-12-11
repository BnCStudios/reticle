from pathlib import Path
from PIL import Image
import hashlib,json,tempfile,subprocess
d=Path(__file__).parent
ref={r["file"]:r for r in json.loads((d/"chromium.json").read_text())["rows"]}
got=[]
for l in (d/"frame.log").read_text().splitlines():
    if "OWNED-SVG-INK " not in l: continue
    file,j=l.split("OWNED-SVG-INK ",1)[1].split(" ",1)
    row=json.loads(j); expected=ref[file]
    assert row["certificate"]["document_sha256"]==expected["html_sha256"]
    with tempfile.TemporaryDirectory(dir=d) as tmp:
        a=Path(tmp)/'native.svg';b=Path(tmp)/'native.png';a.write_text(row['svg'])
        subprocess.check_call(['/usr/bin/inkscape',str(a),'--batch-process','--export-area-page','--export-type=png',f'--export-filename={b}'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        crop=Image.open(b).convert('RGB').crop((43,65,56,79))
        sha=hashlib.sha256(crop.tobytes()).hexdigest()
        assert sha==expected['crop_sha256'],(file,sha,expected['crop_sha256'],crop.getpixel((4,6)))
        got.append(dict(file=file,exact_crop_pixels=182,visible_ink_pixels=expected['ink_pixels'],crop_sha256=sha))
assert len(got)==2
print(json.dumps(got,indent=2))
