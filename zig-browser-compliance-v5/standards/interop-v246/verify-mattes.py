#!/usr/bin/env python3
"""Run the bounded native opaque matte lab against exact independent captures."""
import argparse,json,os,subprocess,tempfile
from hashlib import sha256
from itertools import batched
from pathlib import Path

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--captures',type=Path,required=True)
    p.add_argument('--zig',type=Path,required=True)
    p.add_argument('--global-cache',type=Path)
    opt=p.parse_args()
    base=Path(__file__).resolve().parent
    manifest=json.loads((base/'matte-pins.json').read_text())
    record=bytearray()
    def read(source,mode,radius,box):
        k=f'{mode}-r{radius}-{box}'
        m=manifest[source][k]
        body=(opt.captures/source/(k+'.rgba')).read_bytes()
        if sha256(body).hexdigest()!=m['sha'] or len(body)!=4*m['width']*m['height']:
            raise SystemExit(f'Digest or extent mismatch: {source}/{k}')
        return list(batched(body,4))
    for name,matte in {'black':(0,0,0),'white':(255,255,255),'blue':(37,101,173)}.items():
        for box in ('top-right','bottom-right','top-left','straight-right','tile-start'):
            for mode,lane in {'image':1,'fill':0,'full':1,'inset':2}.items():
                rgb=read('stack-all',mode,0,box)
                mask=read('stack-all',mode,16,box)
                ref=read('matte-'+name,mode,16,box)
                for flat,covered,expected in zip(rgb,mask,ref,strict=True):
                    assert expected[3]==255
                    if mode=='inset':
                        # The opaque endpoint already includes the actual
                        # inset; partial inset sources are deliberately held.
                        src=covered[:3]
                    else:
                        src=flat[:3]
                        assert not covered[3] or flat[3]==255
                    record.extend((lane,covered[3],*src,*matte,*expected[:3]))
    assert len(record)==18792*11
    print(f'Verified independent RGBA sources and three opaque mattes: 18792 pixels; fixtures {sha256(record).hexdigest()}',flush=True)
    with tempfile.TemporaryDirectory(prefix='native-opaque-matte-') as root:
        d=Path(root)
        for f in ('rgb_matte.zig','matte-oracle.zig'):
            (d/f).write_bytes((base/f).read_bytes())
        (d/'verified-pixels.bin').write_bytes(record)
        env=os.environ.copy()
        env['ZIG_GLOBAL_CACHE_DIR']=str(opt.global_cache.resolve() if opt.global_cache else d/'global-cache')
        subprocess.run([str(opt.zig.resolve(strict=True)),'test','-fno-llvm','-fno-lld','-OReleaseSafe',
            '--cache-dir',str(d/'cache'),str(d/'matte-oracle.zig')],check=True,cwd=d,env=env)
if __name__=='__main__':
    main()
