#!/usr/bin/env python3
"""Verify detached rounded background stack using only captured RGBA controls."""
import argparse,json
from pathlib import Path
from hashlib import sha256
from itertools import batched

a=argparse.ArgumentParser(description=__doc__)
a.add_argument('captured',type=Path)
a.add_argument('receipt',type=Path)
a=a.parse_args()
captures=json.loads((a.captured/'alpha.json').read_text())
corners={}
for patch in ('top-right','bottom-right','top-left','straight-right','tile-start'):
    def get(mode):
        key=f'{mode}-r16-{patch}'
        body=(a.captured/(key+'.rgba')).read_bytes()
        meta=captures[key]
        assert sha256(body).hexdigest()==meta['sha']
        assert len(body)==meta['width']*meta['height']*4
        return list(batched(body,4))
    fill,image,full,inset=map(get,('fill','image','full','inset'))
    expected=[i if i[3] else f for f,i in zip(fill,image,strict=True)]
    assert full==expected and [a[3] for a in full]==[a[3] for a in inset], patch
    partial=sum(0<i[3]<255 for i in image)
    changed=sum(u[:3]!=v[:3] for u,v in zip(full,inset,strict=True))
    assert (partial,changed)=={
       'top-right':(30,54),'bottom-right':(30,50),'top-left':(0,51),
       'straight-right':(0,6),'tile-start':(0,0),
    }[patch],patch
    if patch=='straight-right':
        for u,v in zip(full,inset,strict=True):
            if u!=v:
                assert v[:3]==tuple(c*236>>8 for c in u[:3])
    corners[patch]={'cells':len(fill),'partial_image_alpha':partial,'inset_rgb_changes':changed}
a.receipt.write_text(json.dumps({'only':'detached authored DPR1 light controls, no native antialiasing or original page claimed',
    'match':'one coverage mask, fill then image then inset; inset preserves alpha','patches':corners},indent=2)+'\n')
print('Rounded stack order verified across five RGBA patches')
