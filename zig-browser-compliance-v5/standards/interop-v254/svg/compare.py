from pathlib import Path
from PIL import Image
import json,hashlib,tempfile,subprocess
d=Path(__file__).parent
ref=json.loads((d/"chromium.json").read_text())
baseline=json.loads((d/"native-baseline.json").read_text())["rows"][0]
hits=[l.split('OWNED-GROUP-SNAPSHOT ',1)[1] for l in (d/"frame.log").read_text().splitlines() if 'OWNED-GROUP-SNAPSHOT ' in l]
assert len(hits)==1
native=json.loads(hits[0])
svg=native['svg']
assert svg==baseline['snapshot']['svg']  # entire actual frame output unchanged
with tempfile.TemporaryDirectory(dir=d) as tmp:
    a=Path(tmp)/'after.svg';b=Path(tmp)/'after.png';a.write_text(svg)
    subprocess.check_call(['/usr/bin/inkscape',str(a),'--batch-process','--export-area-page','--export-type=png',f'--export-filename={b}'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    im=Image.open(b).convert('RGB')
    assert im.size==(120,100)
    assert hashlib.sha256(im.tobytes()).hexdigest()==ref['rgb_sha256']
print(json.dumps(dict(exact_original_svg=True,exact_chromium_pixels=12000,svg_sha256=hashlib.sha256(svg.encode()).hexdigest(),rgb_sha256=ref['rgb_sha256']),indent=2))
