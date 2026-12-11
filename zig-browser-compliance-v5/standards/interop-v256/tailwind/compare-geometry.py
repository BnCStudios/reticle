#!/usr/bin/env python3
"""Compare only present source-owned rows, never count a held code pane as matching."""
from pathlib import Path
from argparse import ArgumentParser
import json
p=ArgumentParser(description=__doc__)
p.add_argument('native',type=Path)
p.add_argument('chromium',type=Path)
a=p.parse_args()
n=json.loads(a.native.read_bytes())
ref=json.loads(a.chromium.read_bytes())
bounds=lambda e,base:[e['x']-base['x'],e['y']-base['y'],e['width'],e['height']]
ids=[870,917,956,1044,1085,1125]
assert n['stdout_bytes']==0 and len(n['native_badges'])==6 and len(n['child_inline_requests'])==18
assert [v[0] for v in n['code_headers']]==ids and not n['header_holds']
assert n['live_inline'][-1]/64==864
copy={r[0]:r[1:] for r in n['copy_used_rects']}
body={r[0]:r[1:] for r in n['code_bodies']}
verified=[]
for panel,expected,head in zip(ids,ref,n['code_headers'],strict=True):
    assert [v/64 for v in copy[head[1]+2]]==expected['copyRelative'],(panel,copy[head[1]+2],expected['copyRelative'])
    assert head[-2]/64==expected['header']['height']
    if panel not in body: continue
    count,tokens,block,scroll,inline=body[panel]
    assert count==len(expected['rows'])
    port=expected['pre']
    real_scroll=max([port['width']]+[r['x']+r['width']-port['x'] for r in expected['rows']])
    assert [block/64,scroll/64,inline/64]==[expected['shell']['height'],real_scroll,expected['shell']['width']]
    clip=bounds(port,expected['shell'])
    rows=[r for r in n['code_rows'] if r[0]==panel]
    assert len(rows)==count
    for r,f in zip(rows,expected['rows'],strict=True):
        assert [v/64 for v in r[2:6]]==bounds(f,expected['shell']),(panel,r,bounds(f,expected['shell']))
        x,y,w,h=bounds(f,expected['shell'])
        cl,ct,cw,ch=clip
        left,top=max(x,cl),max(y,ct)
        assert [v/64 for v in r[7:]]==[left,top,min(x+w,cl+cw)-left,min(y+h,ct+ch)-top]
    verified.append(dict(source=panel,title=expected['title'],line_count=count,token_count=tokens,shell_height=block/64))
print(json.dumps(dict(scope='exact source-owned shell and line geometry; not paint',headers=6,copy_bounds=6,matched_bodies=verified,held=n['body_holds'],stdout_bytes=0),indent=2))
