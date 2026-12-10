#!/usr/bin/env python3
"""Restore only already-pinned public fonts needed by the native archived homepage lane."""
import argparse, concurrent.futures, hashlib, json, subprocess, tempfile
from pathlib import Path
from urllib.parse import urlsplit
p=argparse.ArgumentParser(description=__doc__)
for n in ('font-index','sfnt-index','converter','out'): p.add_argument('--'+n,type=Path,required=True)
a=p.parse_args()
raw=[x for x in json.loads(a.font_index.read_bytes()) if urlsplit(x['url']).netloc=='www.mozilla.org']
gold={x['url']:x for x in json.loads(a.sfnt_index.read_bytes())['results']}
assert len(raw)==8
def sha(d):return hashlib.sha256(d).hexdigest()
a.out.mkdir(parents=True,exist_ok=False)
def fetch(r):
    u=urlsplit(r['url'])
    assert u.scheme=='https' and u.netloc=='www.mozilla.org' and not u.query and not u.fragment
    assert u.path.startswith('/media/protocol/fonts/') and u.path.endswith('.woff2')
    assert r['name']=='font-'+u.path.rsplit('/',1)[-1] and 0<r['bytes']<=256*1024
    dst=a.out/r['name']
    for version in ('--http1.1','--http2'):
        args=['curl','--disable','--fail','--silent','--show-error',version,'--proto','=https',
              '--max-redirs','0','--connect-timeout','8','--max-time','20','--max-filesize',str(256*1024),
              '--compressed','--output',str(dst),'--write-out','%{http_code}',r['url']]
        q=subprocess.run(args,capture_output=True,timeout=24)
        if q.returncode==0 and q.stdout==b'200':
            data=dst.read_bytes()
            assert data.startswith(b'wOF2') and len(data)==r['bytes'] and sha(data)==r['sha256']
            return
    raise RuntimeError('Historical font body not recoverable: '+r['url'])
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    list(pool.map(fetch,raw))
record=a.out/'input.json'
record.write_text(json.dumps(raw,indent=2)+'\n')
convert=subprocess.run(['python3','-B',str(a.converter), '--fonts',str(record),'--out',str(a.out/'sfnt')],
                       capture_output=True,timeout=90,check=True)
results=json.loads(convert.stdout)['results']
for f in results:
    expected=gold[f['url']]
    assert f['woff2_sha256']==expected['woff2_sha256'] and f['sfnt_sha256']==expected['sfnt_sha256']
    assert f['sfnt_name']==expected['sfnt_name'] and f['sfnt_bytes']==expected['sfnt_bytes']
print(json.dumps(dict(schema=1,scope='Hash-pinned WOFF2 originals and independently restored prepared SFNT, no font files embedded.',
    results=[dict(url=r['url'],woff2_sha256=r['woff2_sha256'],sfnt_sha256=r['sfnt_sha256']) for r in results]),indent=2))
