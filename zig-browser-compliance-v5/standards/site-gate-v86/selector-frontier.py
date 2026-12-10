#!/usr/bin/env python3
"""Map the next native gate rule to the exact archived CSS by a bounded ordinal walk."""
import argparse
import hashlib
import json
from pathlib import Path
import re

p = argparse.ArgumentParser(description=__doc__)
for name in ('stylesheet','desktop-report'):
    p.add_argument('--'+name, type=Path, required=True)
a = p.parse_args()
report=json.loads(a.desktop_report.read_bytes())
url='https://getbootstrap.com/docs/5.3/dist/css/bootstrap.min.css'
raw=a.stylesheet.read_bytes()
digest=hashlib.sha256(raw).hexdigest()
assert digest==report['assets'][url]=='9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d'
assert report['viewport']==[1280,800]
before,after=[int(re.search(r'normalized rule (\d+),',report[name]['stderr']).group(1)) for name in ('baseline','candidate')]
assert before==1033 and after==1045
anchor=b'.sticky-top{position:-webkit-sticky;position:sticky;top:0;z-index:1020}'
target=b'.visually-hidden,.visually-hidden-focusable:not(:focus):not(:focus-within)'
assert raw.count(target)==raw.count(anchor)==1
start,end=raw.index(anchor),raw.index(target)
bounded=raw[start:end]
offset=0
rules=[]
def walk(end,active):
    global offset
    while offset<end:
        if bounded[offset:offset+1]==b'}':
            offset+=1
            return
        brace=bounded.index(b'{',offset,end)
        name=bounded[offset:brace]
        if name.startswith(b'@'):
            size=re.fullmatch(rb'@media \(min-width:(\d+)px\)',name)
            assert size
            offset=brace+1
            walk(end,active and 1280>=int(size.group(1)))
        else:
            assert re.fullmatch(rb'\.[a-z-]+',name)
            offset=bounded.index(b'}',brace+1,end)+1
            if active:
                rules.append(name.decode())
walk(len(bounded),True)
assert offset==len(bounded) and len(rules)==after-before
assert rules==['.sticky-top','.sticky-bottom','.sticky-sm-top','.sticky-sm-bottom','.sticky-md-top',
               '.sticky-md-bottom','.sticky-lg-top','.sticky-lg-bottom','.sticky-xl-top','.sticky-xl-bottom',
               '.hstack','.vstack']
print(json.dumps(dict(schema=1,url=report['url'],scope='Exact archived stylesheet. Count active rules only across the bounded anchor range at the pinned width. No edited assets or renderer claim.',
    stylesheet_sha256=digest,viewport=report['viewport'],anchor=dict(native_rule=before,raw_byte=start),
    intervening_active_selectors=rules,frontier=dict(native_rule=after,raw_byte=end,selector=target.decode())),indent=2))
