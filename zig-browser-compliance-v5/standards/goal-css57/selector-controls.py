#!/usr/bin/env python3
"""Authored independent controls; never WPT credit."""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory

parser=argparse.ArgumentParser(description=__doc__)
for k in ("workspace","native","output"):
    parser.add_argument("--"+k,type=Path,required=True)
p=parser.parse_args()
proof=Path(__file__).with_name("selectors-wpt.py")
spec=importlib.util.spec_from_file_location("h",proof)
h=importlib.util.module_from_spec(spec);spec.loader.exec_module(h)
x=h.load_helpers(p.workspace);m=x.m;w=x.wpt
assert m.digest(m.CHROME)==m.helper.CHROME_SHA
native=p.native.resolve(strict=True)
native_pin=m.digest(native)
def doc(css,markup):
    return ('<!doctype html><html><head><link rel="stylesheet" href="/fonts/ahem.css"><style>'
            +'body{margin:0;font:10px/10px Ahem}'+css+'</style></head><body>'+markup+'</body></html>').encode()
tile='div{width:40px;height:10px;background:red}'
green='background:green'
cases={}
def row(name,css,ref,html,refhtml=None):
    cases[name]=(doc(css,html),doc(ref,html if refhtml is None else refhtml))
row('complex-list-max-specificity',tile+'div:is(body > div,#not-there){'+green+'} div.tile{background:red}',tile+'#a{'+green+'}','<div id=a class=tile></div>')
row('where-zero-specificity',tile+'div.tile{'+green+'} div:where(body > div,#not-there){background:red}',tile+'#a{'+green+'}','<div id=a class=tile></div>')
row('relative-child-and-descendant',tile+'div:has(> span > span.on){'+green+'}div:has(> .on){background:blue}',tile+'#a{'+green+'}#b{background:blue}','<div id=a><span><span class=on></span></span></div><div id=b><span class=on></span></div>')
row('relative-next-sibling-rule',tile+'div:has(+ div.on > span){'+green+'}',tile+'#a{'+green+'}','<div id=a></div><div class=on><span></span></div><div></div>')
row('implicit-descendant-stops-at-scope',tile+'div:not(:has(.on)){'+green+'}',tile+'#b{'+green+'}','<div><span class=on></span></div><div id=b class=on></div>')
row('nth-filtered-both-directions',tile+'div:nth-child(2 of body > div.on){'+green+'}div:nth-last-child(1 of .on){background:blue}',tile+'#b{'+green+'}#c{background:blue}','<div class=on></div><div></div><div class=on id=b></div><div class=on id=c></div>')
row('empty-observes-whitespace-not-comments',tile+'div:empty{'+green+'}',tile+'#b{'+green+'}','<div> </div><div id=b><!-- empty --></div>')
row('inline-body-collapses-spaces-over-boundaries',tile+'span{color:green}',tile+'span{color:green}','XX <span>XX</span> <!-- gap --> XX<div></div><span>XX</span> XX','XX <span>XX</span> XX<div></div><span>XX</span> XX')
row('anonymous-break-and-unwrapped-plain-block',tile+'span{color:green}',tile+'span{color:green}p{margin:0}', 'XX<br><span>XX</span><div></div>XX','<p>XX</p><p><span>XX</span></p><div></div><p>XX</p>')
rows=[]
flags=('--certify-static','--standards-body-flow','--recover-static-html',*x.AHEM_FLAGS)
by_path={}
for name,pair in cases.items():
    r={'name':name,'test':f'controls/{name}.html','reference':f'controls/{name}-ref.html','test_ahem':True,'reference_ahem':True,'test_mime':'text/html','reference_mime':'text/html','operator':'=='}
    by_path[r['test']],by_path[r['reference']]=pair
    with TemporaryDirectory() as d:
        captures=[w.zig_pixels(native,m.RASTER,raw,Path(d),s,native_args=flags) for s,raw in zip(('test','reference'),pair,strict=True)]
    r['native']={'status':'refused','details':[v for v in captures if isinstance(v,dict)]} if any(isinstance(v,dict) for v in captures) else w.pair_status(*captures,'==')
    rows.append(r)
h.replay_chromium(x,rows,lambda row,side: by_path[row[side]])
assert m.digest(native)==native_pin
report={'authored_only':True,'native_sha256':native_pin,'chromium_sha256':m.helper.CHROME_SHA,'results':rows}
p.output.write_text(json.dumps(report,indent=2)+'\n')
print({r['name']:(r['native']['status'],r['chromium']['status']) for r in rows})
assert all(r['native']['status']==r['chromium']['status']=='pass' and (i < 7 or r['chromium']['font_requested']) for i,r in enumerate(rows))
