#!/usr/bin/env python3
"""Build local test inputs from separately validated bodies; never ship output."""
import argparse
import hashlib
from io import BytesIO
from fontTools.ttLib import TTFont
import json
from pathlib import Path
from urllib.parse import urlsplit

p=argparse.ArgumentParser(description=__doc__)
for name in ('fonts','decoded-index','assets','output'):
    p.add_argument('--'+name,type=Path,required=True)
args=p.parse_args()
original={f['url']:f for f in json.loads(args.fonts.read_bytes())}
decoded=json.loads(args.decoded_index.read_bytes())['results']
rows=[
    ('mo_regular','MozillaText-Regular.','Mozilla Text',400,'normal'),
    ('mo_medium','MozillaText-SemiBold.','Mozilla Text',600,'normal'),
    ('mo_bold','MozillaText-Bold.','Mozilla Text',700,'normal'),
    ('mo_headline','MozillaHeadline-SemiBold.','Mozilla Headline',600,'normal'),
    ('react_regular','Optimistic_Text_W_Rg.','Optimistic Text',400,'normal'),
    ('react_italic','Optimistic_Text_W_It.','Optimistic Text',400,'italic'),
    ('cff','Source-Code-Pro-Regular.','Source Code Pro',400,'normal'),
]
args.output.mkdir(exist_ok=False,parents=True)
src=args.output/'local-fixtures'
src.mkdir()
punct = [0xA0,0xA9,0xE9,0xF1,0x2013,0x2014,0x2018,0x2019,0x201C,0x201D,0x2026,0x20AC]
lines=['const R=@import("capture_font_registry.zig");','pub const Fixture = struct { descriptor: R.Descriptor, pin: R.Pin, captured: R.Captured, golden: []const Golden };',
       'pub const Golden = struct { scalar: u21, glyph: u16, advance: u16 };',
       'pub const extended_ranges = [_]R.Range{.{.first=32,.last=126},.{.first=0xA0,.last=0xFF},.{.first=0x2013,.last=0x2026},.{.first=0x20AC,.last=0x20AC}};',
       'const ascii = [_]R.Range{.{.first=32,.last=126}};']
def digest(b): return hashlib.sha256(b).hexdigest()
def literal(hex_text): return '.{'+','.join(str(x) for x in bytes.fromhex(hex_text))+'}'
for var,prefix,family,weight,style in rows:
    item,=[x for x in decoded if x['sfnt_name'].startswith(prefix)]
    a=original[item['url']]
    bf=(args.assets/a['name']).read_bytes()
    sf=(args.assets/'sfnt'/item['sfnt_name']).read_bytes()
    assert digest(bf)==a['sha256']==item['woff2_sha256'] and digest(sf)==item['sfnt_sha256']
    assert len(bf)==a['bytes'] and len(sf)==item['sfnt_bytes']
    b_name=var+'.woff2';s_name=var+'.sfnt'
    (src/b_name).write_bytes(bf);(src/s_name).write_bytes(sf)
    url=urlsplit(item['url']); origin=url.scheme+'://'+url.netloc
    font=TTFont(BytesIO(sf),lazy=False)
    cmap=font.getBestCmap()
    sequences=[]
    for scalar in [*range(32,127),*punct]:
        glyph_name=cmap.get(scalar)
        if glyph_name is None:
            assert var=='cff', (var, scalar)
            continue
        sequences.append(f'.{{.scalar={scalar},.glyph={font.getGlyphID(glyph_name)},.advance={font["hmtx"][glyph_name][0]}}}')
    lines.append('const '+var+'_golden = [_]Golden{'+','.join(sequences)+'};')
    origin_path=f'.origin="{origin}",.path="{url.path}"'
    lines.append(f'pub const {var}: Fixture = .{{ .descriptor=.{{.family="{family}",.weight={weight},.style=.{style},.ranges=&ascii}},'
        f'.pin=.{{{origin_path},.woff2_sha256={literal(a["sha256"])},.sfnt_sha256={literal(item["sfnt_sha256"])} }},'
        f'.captured=.{{{origin_path},.raw_woff2=@embedFile("local-fixtures/{b_name}"),.host_decoded_sfnt=@embedFile("local-fixtures/{s_name}")}}, .golden=&{var}_golden }};')
(args.output/'fixtures.zig').write_text('\n'.join(lines)+'\n')
