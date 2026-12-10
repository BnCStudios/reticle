#!/usr/bin/env python3
"""Keep immutable archived CSS only when captured bytes match historical SHA and length."""
import argparse, concurrent.futures, hashlib, json, os, subprocess, tempfile
from pathlib import Path
from urllib.parse import urlsplit
p=argparse.ArgumentParser(description=__doc__)
for n in ('manifest','workspace','out'): p.add_argument('--'+n,type=Path,required=True)
p.add_argument('--public-https',action='store_true')
p.add_argument('--three-css',type=Path)
args=p.parse_args()
data=json.loads(args.manifest.read_bytes())
assert data['manifest']=='70e40cd70ce9af4b8ed7c50723fe0709289f7a120a54b158f4d8396aa061ed01'
allowed={'www.mozilla.org','react.dev','tailwindcss.com','vercel.com','github.githubassets.com','getbootstrap.com','threejs.org'}
local={
    'https://getbootstrap.com/docs/5.3/dist/css/bootstrap.min.css': args.workspace/'dashboard-static-v24/bootstrap.min.css',
    'https://getbootstrap.com/docs/5.3/examples/dashboard/dashboard.css': args.workspace/'dashboard-static-v24/dashboard.css',
}
if args.three_css:local['https://threejs.org/examples/main.css']=args.three_css
out=args.out
out.mkdir(parents=True,exist_ok=True)
def sha(raw):return hashlib.sha256(raw).hexdigest()
pins={}
for site in data['rows']:
    for row in site['ordered_stylesheet_occurrences']:
        url=row['url']; pin=row['known_pin']
        if url in pins:assert pins[url]==pin
        pins[url]=pin
assert len(pins)==62 and len([r for r in pins.values() if r])==23

def resolve(item):
    url, pin=item
    key={'url':url}
    if pin is None:return dict(key,status='no_historical_pin')
    key.update(bytes=pin['bytes'],sha256=pin['sha256'])
    assert 0<pin['bytes']<=2*1024*1024
    def verified(raw):return len(raw)==pin['bytes'] and sha(raw)==pin['sha256']
    target=out/('asset-'+pin['sha256'])
    if target.exists() and verified(target.read_bytes()):return dict(key,status='exact',source='verified_cache')
    if url in local:
        raw=local[url].read_bytes()
        if not verified(raw):raise ValueError('historical local pin mismatch: '+url)
        target.write_bytes(raw)
        return dict(key,status='exact',source='verified_archive')
    if not args.public_https:return dict(key,status='historical_pin_no_body')
    u=urlsplit(url)
    if u.scheme!='https' or u.netloc not in allowed or u.query or u.fragment or not u.path.endswith('.css'):
        raise ValueError('route not in direct historical stylesheet allowlist: '+url)
    with tempfile.TemporaryDirectory(prefix='historical-css-') as d:
        body=Path(d)/'response'
        statuses=[]
        for version in ('--http1.1','--http2'):
            cmd=['curl','--disable','--fail','--silent','--show-error','--proto','=https','--connect-timeout','8',
                 '--max-time','22','--max-filesize',str(2*1024*1024),'--compressed','--max-redirs','0',version,
                 '--output',str(body),'--write-out','%{http_code}',url]
            q=subprocess.run(cmd,capture_output=True,timeout=24)
            statuses.append({'curl_exit':q.returncode,'http':q.stdout.decode().strip()})
            if q.returncode==0 and q.stdout==b'200':
                raw=body.read_bytes()
                if verified(raw):
                    target.write_bytes(raw)
                    return dict(key,status='exact',source='direct_public_https')
                return dict(key,status='retrieval_did_not_match_historical_pin',attempts=statuses)
        return dict(key,status='historical_pin_no_body',attempts=statuses)

with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
    rows=list(pool.map(resolve,sorted(pins.items())))
exact={r['url'] for r in rows if r['status']=='exact'}
site_coverage=[]
for site in data['rows']:
    links=[x['url'] for x in site['ordered_stylesheet_occurrences']]
    site_coverage.append(dict(url=site['final_url'],stylesheet_occurrences=len(links),exact_occurrences=sum(u in exact for u in links),
                              exact_complete_authored_stylesheet_set=bool(links) and all(u in exact for u in links)))
record={'schema':1,'scope':'Exact digest-authenticated historic linked CSS bodies only. This is not complete document assets, live browsing, execution or rendering support.',
        'original_document_manifest_sha256':data['manifest'],'historical_asset_manifest_sha256':sha(args.manifest.read_bytes()),
        'exact_unique_css':len(exact),'historical_unique_pins':23,'total_unique_css':62,
        'site_coverage':site_coverage,'asset_results':rows}
print(json.dumps(record,indent=2))
