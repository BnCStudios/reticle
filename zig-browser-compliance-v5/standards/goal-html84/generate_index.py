"""Generate pure Zig lookup data from a pinned WHATWG Encoding checkout."""
import argparse, hashlib, json, re
from pathlib import Path
PIN='7d2e3e08e11f57ba1b080390b490d53648c6f69c'
def blob(data):return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
def main():
    p=argparse.ArgumentParser()
    p.add_argument('source',type=Path)
    p.add_argument('pins',type=Path)
    p.add_argument('out',type=Path)
    a=p.parse_args()
    manifest=json.loads(a.pins.read_bytes())
    def read(name):
        b=(a.source/name).read_bytes()
        assert blob(b)==manifest[name]
        return b.decode()
    groups=json.loads(read('encodings.json'))
    names=sorted({e['name'].lower() for g in groups for e in g['encodings']})
    aliases=sorted((label,e['name'].lower()) for g in groups for e in g['encodings'] for label in e['labels'])
    assert len(aliases)==len({l for l,k in aliases})
    idx={k[6:-4]:k for k in manifest if k.startswith('index-')}
    assert set(idx)<=set(names)
    with a.out.open('w') as out:
        print('// Generated from WHATWG Encoding, commit '+PIN+'.',file=out)
        print('// Copyright © WHATWG (Apple, Google, Mozilla, Microsoft); BSD-3-Clause.',file=out)
        print('pub const Encoding = enum {',file=out)
        for n in names: print('    @"'+n+'",',file=out)
        print('};\npub const Label = struct { name: []const u8, encoding: Encoding };\npub const labels = [_]Label{',file=out)
        for label,n in aliases: print(f'    .{{ .name = "{label}", .encoding = .@"{n}" }},',file=out)
        print('};\npub fn singleByteIndex(encoding: Encoding) ?*const [128]u16 {\n    return switch (encoding) {',file=out)
        for n in sorted(idx): print(f'        .@"{n}" => &@"index-{n}",',file=out)
        print('        .@"iso-8859-8-i" => &@"index-iso-8859-8",\n        else => null,\n    };\n}',file=out)
        for n,k in sorted(idx.items()):
            values=[0xfffd]*128
            for ln in read(k).splitlines():
                m=re.match(r'^\s*(\d+)\s+(0x[0-9a-fA-F]+)\s',ln)
                if m: values[int(m[1])]=int(m[2],16)
            print(f'const @"index-{n}" = [128]u16{{',file=out)
            for i in range(0,128,8):
                print('    '+''.join('0x%04x, '%v for v in values[i:i+8]).rstrip(), file=out)
            print('};',file=out)
if __name__=='__main__':main()
