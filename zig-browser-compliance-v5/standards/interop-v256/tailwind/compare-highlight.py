import json
import sys
from pathlib import Path
ref, native = [json.loads(Path(p).read_text()) for p in sys.argv[1:]]
assert native['exit'] == 1 and native['stdout_bytes'] == 0
to64 = lambda seq: tuple(round(x*64) for x in seq)
pane_by_source = {956: 'vite.config.ts',1125:'HTML'}
by_title={p['title']:p for p in ref['panes']}
code_bodies={v[0]: v for v in native['code_bodies']}
def intersect(a,b):
    x,y,w,h=a; bx,by,bw,bh=b
    l,t=max(x,bx),max(y,by)
    return l,t,min(x+w,bx+bw)-l,min(y+h,by+bh)-t
checks=[]
for source,title in pane_by_source.items():
    p=by_title[title]
    body=code_bodies.get(source)
    if body is None:
        checks.append({'source':source,'title':title,'blocked':dict(native['body_holds']).get(str(source),'header or earlier hold')})
        continue
    rs=[r for r in native['code_rows'] if r[0]==source]
    assert len(rs)==p['sourceLineCount'] and body[3]==round(p['naturalHeight']*64)
    for want in p['rows']:
        row=rs[want['ordinal']]
        _, dom, x,y,w,h, advance, cx,cy,cw,ch=row
        assert (x,y,w,h)==to64(want['rect']), (title,dom,row,want['rect'])
        assert (cx,cy,cw,ch)==to64(intersect(want['rect'],want['clip'])), (title,dom,row,want['clip'])
        needle=f'Tailwind native code line deferred ink: source={dom} '
        assert needle in native['stderr']
        checks.append({'source':source,'title':title,'row':dom,'rect64':[x,y,w,h],'clip64':[cx,cy,cw,ch],'retained_ink':True})
print(json.dumps({'matches_or_explicit_holds':checks,'rendered_frame':False}, indent=2))
