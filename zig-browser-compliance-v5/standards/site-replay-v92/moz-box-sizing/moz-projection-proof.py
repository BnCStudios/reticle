#!/usr/bin/env python3
"""Verify a fixed replay projection without masking the real CSS aliases."""
import argparse, importlib.util, json, tempfile
from io import BytesIO
from pathlib import Path
from PIL import Image, ImageChops
p=argparse.ArgumentParser(description=__doc__)
for name in ('pair','harness','baseline','candidate','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
s=importlib.util.spec_from_file_location('pair',a.pair);pair=importlib.util.module_from_spec(s);s.loader.exec_module(pair)
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
h=pair.import_fixture(a.harness)
pair.ORIGIN='https://assets.example';pair.DOC='/box.html';pair.VIEW=(140,90)
sheet='/box.css'
markup=b'<!doctype html><link rel=stylesheet href="/box.css"><div></div>'
raw='body{margin:0}div{display:block;width:20px;height:12px;padding:1px;border:1px solid black;background-color:green;'
rows={
    'webkit_only':('-webkit-box-sizing:border-box','border-box',True,True),
    'normal_standard_last':('-webkit-box-sizing:border-box;box-sizing:content-box','content-box',True,True),
    'normal_webkit_last':('box-sizing:content-box;-webkit-box-sizing:border-box','border-box',True,True),
    'important_webkit_first':('-webkit-box-sizing:border-box!important;box-sizing:content-box','border-box',True,True),
    'important_standard_first':('box-sizing:content-box!important;-webkit-box-sizing:border-box','content-box',True,True),
    'equal_priority_alias_last':('box-sizing:content-box!important;-webkit-box-sizing:border-box!important','border-box',True,True),
    'equal_priority_standard_last':('-webkit-box-sizing:border-box!important;box-sizing:content-box!important','content-box',True,True),
    'unknown_moz_cannot_win':('box-sizing:content-box;-moz-box-sizing:border-box','content-box',False,True),
    'moz_does_not_disturb_important_webkit':('-webkit-box-sizing:border-box!important;-moz-box-sizing:border-box;box-sizing:content-box','border-box',False,True),
    'moz_does_not_disturb_important_standard':('box-sizing:content-box!important;-moz-box-sizing:border-box;-webkit-box-sizing:border-box','content-box',False,True),
    'other_moz_spelling_is_not_projected':('box-sizing:border-box;-moz-box-sizing:content-box','border-box',False,False),
    'other_moz_priority_is_not_projected':('box-sizing:content-box;-moz-box-sizing:border-box!important','content-box',False,False),
}
def rgb_and_bounds(png):
    with Image.open(BytesIO(png)) as im:
        img=im.convert('RGB')
        bounds=ImageChops.difference(img,Image.new('RGB',img.size,'white')).getbbox()
        return pair.sha(img.tobytes()),bounds
results=[]
for key,(decl,want,baseline_ok,candidate_ok) in rows.items():
    css=(raw+decl+'}').encode()
    data={pair.DOC:markup,sheet:css}
    pair.ASSETS={pair.DOC:('box.html','text/html',pair.sha(markup)),sheet:('box.css','text/css',pair.sha(css))}
    with tempfile.TemporaryDirectory(prefix='stock-moz-proof-') as tmp:
        old,old_img=pair.native(a.baseline.resolve(),h,data,Path('/usr/bin/inkscape'),Path(tmp),'old')
        new,new_img=pair.native(a.candidate.resolve(),h,data,Path('/usr/bin/inkscape'),Path(tmp),'new')
        ref,chrome=pair.chromium(a.chromium.resolve(),data,lambda page:page.evaluate("""() => {
          const e=document.querySelector('div'),b=e.getBoundingClientRect();
          return {boxSizing:getComputedStyle(e).boxSizing,bounds:[b.x,b.y,b.width,b.height],
                  webkitRegistered:CSS.supports('-webkit-box-sizing','border-box'),
                  mozRegistered:CSS.supports('-moz-box-sizing','border-box')};
        }"""))
    expected=(0,0,20,12) if want=='border-box' else (0,0,24,16)
    assert chrome['observations']==dict(boxSizing=want,bounds=list(expected),webkitRegistered=True,mozRegistered=False)
    assert (old['status']=='rendered')==baseline_ok and (new['status']=='rendered')==candidate_ok
    known=rgb_and_bounds(ref)
    assert known[1]==expected
    if old_img:assert rgb_and_bounds(old_img)==known
    if new_img:assert rgb_and_bounds(new_img)==known
    if old_img and new_img:assert old_img==new_img
    results.append(dict(case=key,style=decl,baseline=old['status'],candidate=new['status'],browser=chrome['observations'],
                        chromium_rgb_sha256=known[0],native_rgb_sha256=known[0] if new_img else None))
print(json.dumps(dict(schema=1,scope='Exact native authored loopback and stock offline Chromium, no official test credit or original-site frame.',
    baseline_sha256=pair.sha(a.baseline.read_bytes()),candidate_sha256=pair.sha(a.candidate.read_bytes()),results=results),indent=2))
