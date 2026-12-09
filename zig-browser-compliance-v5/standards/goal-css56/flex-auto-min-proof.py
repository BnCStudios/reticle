#!/usr/bin/env python3
"""Closed Ahem reftest controls for flex item intrinsic minimum and reflow."""
import argparse
import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--source-root', type=Path, required=True)
    p.add_argument('--candidate', type=Path, required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--with-emergency-wrap', action='store_true')
    opt = p.parse_args()
    tool_dir = opt.source_root.resolve() / 'zig-browser-compliance-v5/standards'
    hspec = importlib.util.spec_from_file_location('helper', tool_dir / 'goal-css55/html-ahem-proof.py')
    helper = importlib.util.module_from_spec(hspec)
    hspec.loader.exec_module(helper)
    h, w, m = helper.h, helper.w, helper.m
    chrome_sha = m.digest(m.CHROME)
    assert chrome_sha == m.helper.CHROME_SHA
    engine = opt.candidate.resolve(strict=True)
    native_sha = m.digest(engine)
    common = '<html xmlns="http://www.w3.org/1999/xhtml"><head><link rel="stylesheet" href="/fonts/ahem.css"/>'
    def doc(css, markup):
        return (common + '<style><![CDATA[body{margin:0}' + css + ']]></style></head><body>' + markup + '</body></html>').encode()
    def scene(inner, extra='', text='XXXXXXXX XXXX', basis='90px', container='100px'):
        rules = '#row{display:flex;width:'+container+';background:yellow}#a{color:black;font:10px/10px Ahem;background:cyan;flex:0 1 '+basis+'}#b{background:lime;flex:0 1 90px}'
        return doc(rules+inner+'#next{width:20px;height:10px;background:blue}'+extra, '<div id="row"><div id="a">'+text+'</div><div id="b"/></div><div id="next"/>')
    def reference(width, height, other, glyph_lines, container=100):
        # Fixed geometry and rectangular 10px Ahem blocks, no flex or text layout.
        rules = f'#row{{width:{container}px;height:{height}px;background:yellow}}#a{{position:absolute;left:0;top:0;width:{width}px;height:{height}px;background:cyan}}#b{{position:absolute;left:{width}px;top:0;width:{other}px;height:{height}px;background:lime}}#next{{width:20px;height:10px;background:blue}}'
        markup = '<div id="row"/><div id="next"/><div id="a"/><div id="b"/>'
        for i, spans in enumerate(glyph_lines):
            for idx, (x, chars) in enumerate(spans):
                ident=f'g{i}-{idx}'
                rules += f'#{ident}{{position:absolute;left:{x}px;top:{i*10}px;width:{chars*10}px;height:10px;background:black}}'
                markup += f'<div id="{ident}"/>'
        return doc(rules, markup)
    cases = {
        'min-content-freeze': (scene(''), reference(80,20,20,[[(0,8)],[(0,4)]])),
        'explicit-auto-resets-minimum': (scene('#a{min-width:0}#a{min-width:auto}'), reference(80,20,20,[[(0,8)],[(0,4)]])),
        'clip-is-non-scrollable': (scene('#a{overflow:visible clip}'), reference(80,20,20,[[(0,8)],[(0,4)]])),
        'soft-wrap-recomputes-auto-height': (scene('',text='XXXX XXXX XXXX',basis='120px',container='105px'), reference(60,30,45,[[(0,4)],[(0,4)],[(0,4)]],105)),
        'auto-basis-is-max-content': (scene('#a{flex:0 0 auto}',text='XXXX XXXX',container='120px'), reference(90,10,30,[[(0,4),(50,4)]],120)),
    }
    if opt.with_emergency_wrap:
        cases.update({
            'clip-and-break-word-keep-min-content': (scene('#a{overflow:clip;overflow-wrap:break-word}'), reference(80,20,20,[[(0,8)],[(0,4)]])),
            'hidden-and-break-word-zero-auto-minimum': (scene('#a{overflow:hidden;overflow-wrap:break-word}'), reference(50,30,50,[[(0,5)],[(0,3)],[(0,4)]])),
            'opposite-axis-hidden-preserves-horizontal-clip': (scene('#a{overflow:clip hidden;overflow-wrap:break-word}'), reference(80,20,20,[[(0,8)],[(0,4)]])),
            'horizontal-hidden-remains-scrollable-with-vertical-clip': (scene('#a{overflow:hidden clip;overflow-wrap:break-word}'), reference(50,30,50,[[(0,5)],[(0,3)],[(0,4)]])),
            'opposite-axis-hidden-promotes-horizontal-visible': (scene('#a{overflow:visible hidden;overflow-wrap:break-word}'), reference(50,30,50,[[(0,5)],[(0,3)],[(0,4)]])),
            'anywhere-changes-min-content': (scene('#a{overflow-wrap:anywhere}'), reference(50,30,50,[[(0,5)],[(0,3)],[(0,4)]])),
            'definite-preferred-caps-auto-minimum': (scene('#a{width:70px;overflow-wrap:break-word}'), reference(70,20,30,[[(0,7)],[(0,1),(20,4)]])),
            'definite-maximum-caps-auto-minimum': (scene('#a{max-width:70px;overflow-wrap:break-word}'), reference(70,20,30,[[(0,7)],[(0,1),(20,4)]])),
        })
    flags = (*h.PROFILE, '--static-xhtml', *h.AHEM_FLAGS)
    results, rows, original = {}, {}, h.original
    for name, pair in cases.items():
        with TemporaryDirectory(prefix='v56-flex-control-') as td:
            imgs = [w.zig_pixels(engine, m.RASTER, raw, Path(td), side, native_args=flags)
                    for side, raw in zip(('test','ref'),pair,strict=True)]
        errors = [x for x in imgs if isinstance(x,dict)]
        native = {'status':'refused','details':errors} if errors else w.pair_status(*imgs,'==')
        row = dict(test=f'controls/{name}.xht', reference=f'controls/{name}-ref.xht', test_mime='application/xhtml+xml',
                   reference_mime='application/xhtml+xml', test_ahem=True, reference_ahem=True, operator='==')
        rows[name] = row
        results[name] = dict(native=native)
    keyed = {row['test']: cases[name] for name, row in rows.items()}
    try:
        h.original = lambda row, side, _b: keyed[row['test']][side == 'reference']
        h.chromium(list(rows.values()), {})
    finally:
        h.original = original
    for name, row in rows.items():
        results[name]['chromium'] = row['chromium']
    declines={}
    for label, rules in {
        'unbreakable-overflow-still-refused':'#a{overflow:hidden}',
        'forced-scrollbar-still-refused':'#a{overflow:scroll}',
        'non-leaf-clipping-still-refused':'#row{overflow:hidden}',
        'column-scroll-still-refused':'#row{flex-direction:column}#a{overflow:hidden}',
    }.items():
        proc=subprocess.run([str(engine),'snapshot','--viewport','800','600',*flags],input=scene(rules),capture_output=True,timeout=8)
        declines[label] = {'refused_atomically':bool(proc.returncode and not proc.stdout), 'reason':proc.stderr.decode().splitlines()[0] if proc.stderr else None}
    assert m.digest(engine) == native_sha
    report=dict(authored_only=True,native_sha256=native_sha,chromium_sha256=chrome_sha,cases=results,declines=declines)
    opt.output.write_text(json.dumps(report,indent=2)+'\n')
    print({key:[item['status'] for item in value.values()] for key,value in results.items()})
    print(declines)
    return int(not all(item['status']=='pass' for value in results.values() for item in value.values()) or not all(x['refused_atomically'] for x in declines.values()))

if __name__ == '__main__':
    raise SystemExit(main())
