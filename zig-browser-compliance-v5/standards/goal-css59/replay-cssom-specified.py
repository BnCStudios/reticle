"""Run unchanged closed CSSOM variants against exact native and sandboxed Chromium."""
import argparse, gzip, importlib.util, json
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
from hashlib import sha256
from pathlib import Path
from collections import Counter

def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--corpus-root", type=Path, required=True)
    cli.add_argument("--ledger", type=Path, required=True)
    cli.add_argument("--native",type=Path,required=True)
    cli.add_argument("--baseline",type=Path,required=True)
    cli.add_argument("--chromium",type=Path,required=True)
    cli.add_argument("--output",type=Path,required=True)
    cli.add_argument("--known-report",type=Path,
        help="Rerun exact winner roster after integration; always retain old URLs")
    a=cli.parse_args()
    standard=a.corpus_root/'zig-browser-compliance-v5/standards'
    module=importlib.util.spec_from_file_location('exact',standard/'goal-css47/cssom-exact.py')
    m=importlib.util.module_from_spec(module)
    module.loader.exec_module(m)
    census=json.loads((standard/'goal-css48/release-specified.json').read_bytes())
    ledger=json.loads(a.ledger.read_bytes())
    prior=set(ledger['verified_urls'])
    assert len(prior)==ledger['verified']==2052 and ledger['denominator']==40514
    assert ledger['revision']==census['revision']==m.REVISION and census['population']==40514
    assert sha256(m.INV.read_bytes()).hexdigest()==census['inventory_sha256']
    roster=census['results']
    assert len(roster)==len({r['id'] for r in roster})
    desired=None
    if a.known_report:
        last=json.loads(gzip.decompress(a.known_report.read_bytes()))
        assert last['revision']==m.REVISION and last['denominator']==40514 and last['chromium_sha256']==m.CHROME
        desired=set(last['new_verified_ids'])
        assert desired <= {r['id'] for r in roster} - prior
    native_sha=sha256(a.native.read_bytes()).hexdigest()
    baseline_sha=sha256(a.baseline.read_bytes()).hexdigest()
    assert sha256(a.chromium.read_bytes()).hexdigest()==m.CHROME
    @lru_cache(maxsize=65536)
    def query(exe,property_,value):
        return m.native_query(exe,(property_,value))
    def score(row):
        raw=m.verified_bytes(m.SOURCE/row['path'], ('100644',row['blob']))
        assert sha256(raw).hexdigest()==row['sha256']
        doc=m.Fixture(raw)
        calls=[c for script in doc.scripts for c in m.parse_calls(script)]
        assert calls==row['calls'] and doc.helpers==row['helpers']
        observations=[query(a.native,c['property'],c['value']) for c in calls]
        status=[m.assess(c,o) for c,o in zip(calls,observations,strict=True)]
        complete=all(x=='pass' for x in status)
        base_complete=None
        if row['id'] not in prior and complete:
            base_complete=all(m.assess(c,query(a.baseline,c['property'],c['value']))=='pass' for c in calls)
        return {k:row[k] for k in ('id','path','blob','sha256','helpers','calls')} | {
            'live': observations,'status':status,'native_complete':complete,'baseline_complete':base_complete}
    selected=[r for r in roster if r['id'] in prior or desired is None or r['id'] in desired]
    selected=[r for r in selected if r['id'] in prior or r['id'] in {
      '/css/css-box/parsing/width-invalid.html', '/css/css-anchor-position/parsing/position-try-fallbacks-parsing.html', '/css/css-color-hdr/parsing.html', '/css/css-images/parsing/gradient-position-valid.html', '/css/css-images/parsing/gradient-position-invalid.html', '/css/css-images/parsing/image-function-invalid.html', '/css/css-images/parsing/conic-gradient-calc-angle-percentage-valid.html', '/css/css-images/parsing/conic-gradient-calc-angle-percentage-invalid.html'}]
    with ThreadPoolExecutor(max_workers=1) as pool:
        scored=list(pool.map(score,selected))
    retained=[r for r in scored if r['id'] in prior]
    losses=[r['id'] for r in retained if not r['native_complete']]
    fresh=[r for r in scored if r['id'] not in prior]
    ready=[r for r in fresh if r['native_complete']]
    print(f'{len(ready)} of {len(fresh)} uncredited variants native-complete, {len(retained)} prior checked, {len(losses)} losses',flush=True)
    controls=m.authored()
    ref=m.chromium_run(a.chromium,ready,controls)
    for ctrl in controls:
        witness=ref.pop(ctrl['id'])
        valid=all(m.assess(c,query(a.native,c['property'],c['value']))=='pass' for c in ctrl['calls'])
        assert valid==(witness['status']=='match')==ctrl['pass_expected']
        assert witness['harness_status']==0 and witness['complete_names'] and witness['all_requests_expected']
    for r in fresh:
        r['fresh_chromium']=ref.get(r['id'],{'status':'not_run'})
    paired=[r for r in ready if r['fresh_chromium']['status']=='match']
    positive={c['property'] for r in [*paired, *retained] if r['native_complete'] for c in r['calls'] if c['accepted']}
    unsupported_negative=[r['id'] for r in paired if not {c['property'] for c in r['calls']}<=positive]
    wins=[r['id'] for r in paired if r['id'] not in unsupported_negative]
    if desired is not None:
        assert set(wins)==desired
    assert sha256(a.native.read_bytes()).hexdigest()==native_sha
    assert sha256(a.baseline.read_bytes()).hexdigest()==baseline_sha
    result={'revision':m.REVISION,'denominator':40514,'kind':'specified',
            'native_sha256':native_sha,'baseline_native_sha256':baseline_sha,'chromium_sha256':m.CHROME,
            'retained_ids':[r['id'] for r in retained if r['native_complete']],
            'lost_prior_ids':losses,'new_verified_ids':wins,
            'new_native_behavior_ids':[r['id'] for r in paired if r['id'] in wins and r['baseline_complete'] is False],
            'negative_only_without_positive_proof':unsupported_negative,'admitted':len(fresh),
            'reference_dispositions':dict(Counter(r['fresh_chromium']['status'] for r in fresh)),
            'results':fresh}
    a.output.write_bytes(gzip.compress(json.dumps(result,separators=(',',':'),ensure_ascii=False).encode(),mtime=0))
    print(f'{len(wins)} exact new variants; {len(result["new_native_behavior_ids"])} changed native behavior; {len(losses)} losses',flush=True)

if __name__=='__main__':
    main()
