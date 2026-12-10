"""Recheck the original script-free, closed CSS container reftest slice."""
from argparse import ArgumentParser
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha1,sha256
from io import BytesIO
import json,re,subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

from PIL import Image
from playwright.sync_api import sync_playwright


def sha(data):
    return sha256(data).hexdigest()


csp=("default-src 'none'; style-src 'unsafe-inline'; script-src 'none'; "
     "img-src 'none'; connect-src 'none'; object-src 'none'; base-uri 'none'")
pin="5dc253a7c5ede63ef7a5ba78dd38d1382632dfba7209f76cd2b101d4068a71da"
chrome_pin="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
SIZE=(512,400)


def native(exe, raw, _: str):
    args=[str(exe),"snapshot","--certify-static","--fixed-first-frame","--standards-body-flow",
          "--viewport",str(SIZE[0]),str(SIZE[1])]
    if re.search(rb'@container\b',raw,re.I):
        args.append("--container-first-frame")
    r=subprocess.run(args,input=raw,capture_output=True,check=False,timeout=12)
    if r.returncode:
        assert not r.stdout, r.stderr
        return {"status":"refused","code":r.returncode,"reason":r.stderr.decode("utf-8","replace").splitlines()[-1]}
    out=json.loads(r.stdout)
    with TemporaryDirectory() as d:
        svg, png = [Path(d)/p for p in ("frame.svg","frame.png")]
        svg.write_text(out["svg"])
        subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page",
                        f"--export-width={SIZE[0]}",f"--export-height={SIZE[1]}",f"--export-filename={png}"],
                       capture_output=True,check=True,timeout=14)
        im=Image.open(png).convert("RGB")
        assert im.size==SIZE
        return {"status":"rendered","rgb_sha256":sha(im.tobytes()),"nonuniform":im.getcolors(maxcolors=1) is None}


def main():
    p=ArgumentParser()
    for k in ('catalog','corpus','prior','chromium','candidate','out'):
        p.add_argument('--'+k,type=Path,required=True)
    a=p.parse_args()
    raw=a.catalog.read_bytes()
    assert sha(raw)==pin and sha(a.chromium.read_bytes())==chrome_pin
    j=json.loads(raw)
    ledger=json.loads(a.prior.read_bytes())
    assert ledger['revision']==j['revision'] and ledger['denominator']==40514
    previous=set(ledger['verified_urls'])
    candidates=[r for r in j["results"] if r["test"].startswith("css/css-conditional/container-queries/")
                and r['url'] not in previous and not r['test_ahem'] and not r['reference_ahem']
                and r['test_mime']==r['reference_mime']=="text/html" and not r['metadata']]
    def bytes_for(r,s):
        t=(a.corpus/r[s]).read_bytes()
        assert sha(t)==r[s+'_sha256']
        assert sha1(f"blob {len(t)}\0".encode()+t).hexdigest()==r[s+'_blob']
        return t
    def run(r):
        data={s:bytes_for(r,s) for s in ('test','reference')}
        return {**r,'native':{s:native(a.candidate,raw,s) for s,raw in data.items()}}
    with ThreadPoolExecutor(4) as pool:
        rows=list(pool.map(run,candidates))
    with sync_playwright() as w:
        browser=w.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True)
        for r in rows:
            if any(z['status']!='rendered' for z in r['native'].values()):
                r['disposition']='native_refused'
                continue
            observation={}
            for side in ('test','reference'):
                url="https://wpt.invalid/"+r[side]
                body=bytes_for(r,side)
                ctx=browser.new_context(offline=True,java_script_enabled=False,service_workers="block",
                                        viewport={'width':SIZE[0],'height':SIZE[1]})
                def route(req):
                    if req.request.url==url:
                        req.fulfill(status=200,headers={'content-type':'text/html','content-security-policy':csp},body=body)
                    else:
                        req.abort()
                ctx.route("**/*",route)
                page=ctx.new_page()
                assert page.goto(url).ok
                im=Image.open(BytesIO(page.screenshot())).convert("RGB")
                assert im.size==SIZE
                observation[side]={"rgb_sha256":sha(im.tobytes()),"nonuniform":im.getcolors(maxcolors=1) is None}
                ctx.close()
            r['chromium']=observation
            cross=all(r['native'][s]['rgb_sha256']==observation[s]['rgb_sha256'] for s in observation)
            meaningful=any(v['nonuniform'] for v in observation.values())
            identity=observation['test']['rgb_sha256']==observation['reference']['rgb_sha256']
            upstream=(r['operator']=='==' and identity) or (r['operator']=='!=' and not identity)
            r['disposition']='verified' if cross and meaningful and upstream else 'uncredited_comparison'
        browser.close()
    report={'catalog_sha256':pin,'chromium_sha256':chrome_pin,'native_sha256':sha(a.candidate.read_bytes()),
            'revision':j['revision'],'viewport':SIZE,'computed_corpus_bias':'only closed script-free static HTML, exact nonuniform dual-engine pixels on both original sides',
            'dispositions':Counter(r['disposition'] for r in rows),
            'new_verified_ids':sorted(r['url'] for r in rows if r['disposition']=='verified'),'rows':rows}
    a.out.write_text(json.dumps(report,indent=2,sort_keys=True)+'\n')
    print(report['dispositions'],report['new_verified_ids'])


if __name__=='__main__':
    main()
