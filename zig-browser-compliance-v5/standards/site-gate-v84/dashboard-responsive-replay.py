#!/usr/bin/env python3
"""Replay the real, separately pinned scripts-off 390px Dashboard reference."""
import argparse
import importlib.util
from io import BytesIO
import json
from pathlib import Path
from PIL import Image
p=argparse.ArgumentParser(description=__doc__)
for n in ('project','baseline','candidate','chromium','dashboard-tool','out'):
    p.add_argument('--'+n,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
pair.VIEW=(390,800)
EXPECTED_REFERENCE="28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3"
root=a.project.resolve(strict=True)
harness=pair.import_fixture(root/"site-comparison-v23/replay.py")
pins={route:(root/"dashboard-static-v24"/data[0]).read_bytes() for route,data in pair.ASSETS.items()}
assert all(pair.sha(pins[route])==data[2] for route,data in pair.ASSETS.items())
assert pins[pair.DOC]==(root/"site-comparison-v17/working-inputs/bootstrap-dashboard.html").read_bytes()
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
ref,info=pair.chromium(chrome,pins)
assert pair.sha(ref)==EXPECTED_REFERENCE
a.out.mkdir(parents=True,exist_ok=False)
ink=Path('/usr/bin/inkscape')
left,_=pair.native(a.baseline.resolve(strict=True),harness,pins,ink,a.out,'zig-baseline')
right,image=pair.native(a.candidate.resolve(strict=True),harness,pins,ink,a.out,'zig-candidate')
result={'scope':'Linked-asset scripts-off responsive probe only. Same archived document/response bytes and saved v83 390px Chromium PNG digest. Not part of the original ten-site desktop roster.',
        'url':pair.ORIGIN+pair.DOC,'viewport':list(pair.VIEW),
        'assets':{pair.ORIGIN+p:pair.sha(b) for p,b in pins.items()},
        'chromium':info,'baseline':left,'candidate':right}
if image:
    with Image.open(BytesIO(ref)) as b, Image.open(BytesIO(image)) as n:
        b,n=b.convert('RGB'),n.convert('RGB')
        bb,nb=b.tobytes(),n.tobytes()
        errors=sum(bb[i:i+3]!=nb[i:i+3] for i in range(0,len(bb),3))
        result['visual']={'different_rgb_pixels':errors,'total_pixels':b.width*b.height}
        combined=Image.new('RGB',(780,800))
        combined.paste(b,(0,0)); combined.paste(n,(390,0))
        combined.save(a.out/'chromium-left-zig-right.png')
(a.out/'report.json').write_text(json.dumps(result,indent=2)+'\n')
print(json.dumps({k:v['status'] for k,v in result.items() if k in {'baseline','candidate'}}))
