#!/usr/bin/env python3
"""Detached preparation proof: hash-bound WOFF2 -> normalized SFNT, not shipped or browser integration."""
import argparse
import ctypes as C
import ctypes.util
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from types import SimpleNamespace
from fontTools.ttLib import TTFont, woff2

p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--fonts',type=Path,required=True)
p.add_argument('--out',type=Path,required=True)
a=p.parse_args()
a.out.mkdir(exist_ok=False,parents=True)
lib=C.CDLL(ctypes.util.find_library('brotlidec'))
decode=lib.BrotliDecoderDecompress
decode.argtypes=(C.c_size_t,C.c_void_p,C.POINTER(C.c_size_t),C.c_void_p)
decode.restype=C.c_int
def decompress(data):
    assert len(data)<=256*1024
    out=C.create_string_buffer(1024*1024)
    size=C.c_size_t(len(out))
    if decode(len(data),data,C.byref(size),out)!=1: raise ValueError('bounded Brotli decode failed')
    return out.raw[:size.value]
woff2.haveBrotli=True
woff2.brotli=SimpleNamespace(decompress=decompress)
results=[]
for r in json.loads(a.fonts.read_bytes()):
    assert r['url'].startswith(('https://www.mozilla.org/','https://react.dev/'))
    body=(a.fonts.parent/r['name']).read_bytes()
    assert body[:4]==b'wOF2' and len(body)==r['bytes'] and sha256(body).hexdigest()==r['sha256']
    assert len(body)<=256*1024 and int.from_bytes(body[16:20],'big')<=1024*1024
    input=BytesIO(body); output=BytesIO()
    woff2.decompress(input,output)
    sfnt=output.getvalue()
    assert len(sfnt)<=1024*1024
    dst=a.out/(r['name'].removeprefix('font-').removesuffix('.woff2')+'.sfnt')
    dst.write_bytes(sfnt)
    f=TTFont(BytesIO(sfnt),lazy=False)
    def features(tag):
        if tag not in f: return []
        return sorted(set(x.FeatureTag for x in f[tag].table.FeatureList.FeatureRecord))
    results.append(dict(url=r['url'],woff2_sha256=r['sha256'],sfnt_sha256=sha256(sfnt).hexdigest(),
        sfnt_bytes=len(sfnt),sfnt_name=dst.name,tables=sorted(t for t in f.keys() if t!='GlyphOrder'),glyphs=len(f.getGlyphOrder()),
        charmap_entries=len(f.getBestCmap()),gsub=features('GSUB'),gpos=features('GPOS'),
        variation='fvar' in f,truetype=sfnt[:4]==b'\0\1\0\0'))
print(json.dumps(dict(schema=1, scope='Independent diagnostics only. WOFF2 bytes pinned on first recovery; conversion uses FontTools and libbrotli, no dependency added to native browser.',results=results),indent=2))
