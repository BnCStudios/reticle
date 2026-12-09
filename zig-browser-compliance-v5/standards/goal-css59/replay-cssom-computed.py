"""Probe exact original pinned CSSOM fixtures; count only full new matches."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import importlib.util
import os
import re
import gzip
import json
from functools import lru_cache
from hashlib import sha256
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = Path(os.environ.get("CSSOM_CORPUS_ROOT", Path.cwd())).resolve()
DIR = ROOT / 'zig-browser-compliance-v5/standards'
spec = importlib.util.spec_from_file_location('old_replay',DIR/'goal-css53/replay-cssom.py')
old = importlib.util.module_from_spec(spec)
spec.loader.exec_module(old)
scope = set("background-image position-try text-size-adjust clip clip-path shape-outside offset-path offset-anchor offset-position offset-distance offset-rotate grid-auto-columns grid-auto-rows border-spacing margin-trim text-fit overlay scroll-marker-group transition-duration transition-delay scroll-margin scroll-margin-top scroll-margin-right scroll-margin-bottom scroll-margin-left scroll-padding scroll-padding-top scroll-padding-right scroll-padding-bottom scroll-padding-left".split())

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--ledger", type=Path, required=True)
    p.add_argument('--kind', choices=('specified','computed'), required=True)
    p.add_argument('--native', type=Path, required=True)
    p.add_argument('--baseline', type=Path)
    p.add_argument('--chromium', type=Path)
    p.add_argument('--out', type=Path, required=True)
    p.add_argument('--all-admitted', action='store_true')
    p.add_argument("--workers", type=int, choices=range(1, 6), default=2)
    p.add_argument("--known-report", type=Path, help="Replay previously paired candidate IDs and every predecessor ID")
    p.add_argument('--stage-native-report', type=Path,
        help='Select observed native behavior gains, never advertised as reference passes.')
    a=p.parse_args()
    ledger=json.loads(a.ledger.read_text())
    prior=set(ledger["verified_urls"])
    assert len(prior)==ledger["verified"]==2052 and ledger["denominator"]==40514 and ledger["revision"]==old.specmod.REVISION
    native=a.native.resolve(strict=True)
    digest=sha256(native.read_bytes()).hexdigest()
    rows,_=old.prep(a.kind)
    if a.kind=='specified':
        # Exact prior full-roster snapshot, not the predecessor's targeted subset.
        census=json.loads((DIR/'goal-css48/release-specified.json').read_bytes())
        assert census['revision']==old.specmod.REVISION and census['population']==40514
        existing={r['id'] for r in rows}
        rows.extend(r for r in census['results'] if r['id'] not in existing)
    else:
        # Include closed geometry-tagged computed variants only when our target
        # properties do not require geometry and every context assertion is covered.
        by_id={r['id'] for r in rows}
        corpus=json.loads(old.base.ROSTER.read_bytes())
        for row in corpus['results']:
            if row['id'] in by_id or not row.get('calls') or not {c['property'] for c in row['calls']} <= scope:
                continue
            raw=old.verified(row)
            tier,checked=old.base.m.classify(raw)
            assert tier==row['tier'] and all(row[k]==v for k,v in checked.items())
            try:
                setup,_=old.base.m.static_context(old.base.m.Fixture(raw).setup)
            except old.base.m.Refusal:
                continue
            if any(x['property']!='font-size' for x in setup):continue
            context=old.base.case_context({**row,'setup':setup})
            if {c["property"] for c in row["calls"]} == {"text-size-adjust"}:
                # The first element child is the only plausible fact we
                # model here. Scripts and helpers are unchanged and any
                # different source topology is an explicit refusal.
                roster=re.search(rb'<body>\s*(<div id="target"></div>)\s*<script>.*?</script>\s*</body>',raw,re.S)
                if not roster: continue
                context['target_sibling_index']=1
            rows.append({**row,'context':context})
    selected=[r for r in rows if r['id'] not in prior and r.get('calls') and (a.all_admitted or {c['property'] for c in r['calls']} <= scope)]
    if a.stage_native_report:
        native_report=json.loads(gzip.decompress(a.stage_native_report.read_bytes()))
        assert native_report["kind"] == a.kind and native_report["revision"] == old.specmod.REVISION
        assert native_report["denominator"] == 40514 and native_report["native_sha256"] == digest
        assert not native_report["new_verified_ids"]
        desired={r["id"] for r in native_report["results"] if r["live_complete"] and r.get("baseline_native_complete") is False}
        selected=[r for r in selected if r["id"] in desired]
        assert {r["id"] for r in selected} == desired
    if not a.known_report and not a.stage_native_report:
        selected=[r for r in selected if r['id'] in {
            '/css/css-flexbox/balance/flex-line-count-computed.html',
            '/css/css-inline/initial-letter/initial-letter-sign-function.html',
            '/css/css-text-decor/parsing/text-emphasis-style-computed-vertical-lr.html',
            '/css/css-text/parsing/letter-spacing-computed.html',
            '/css/css-text/parsing/word-spacing-computed.html',
            '/css/css-anchor-position/parsing/position-try-computed.html',
            '/css/css-color-hdr/computed.html',
            '/css/css-images/parsing/gradient-position-computed.html',
            '/css/css-images/parsing/image-function-computed.html',
            '/css/css-shapes/shape-outside/values/shape-outside-gradient-computed.html',
        }]
        assert len(selected)==10
    if a.known_report:
        payload = a.known_report.read_bytes()
        old_report = json.loads(gzip.decompress(payload) if a.known_report.suffix == ".gz" else payload)
        assert old_report["kind"] == a.kind and old_report["revision"] == old.specmod.REVISION
        assert old_report["denominator"] == 40514 and old_report["chromium_sha256"] == old.specmod.CHROME
        ids = set(old_report["new_verified_ids"])
        selected = [r for r in selected if r["id"] in ids]
        assert {r["id"] for r in selected} == ids
    retention=[r for r in rows if r['id'] in prior]
    assert len({r['id'] for r in rows})==len(rows)
    @lru_cache(maxsize=65536)
    def specified_observation(exe, prop, value):
        return old.specmod.native_query(exe,(prop,value))
    def score(exe, row):
        if a.kind != 'specified':
            return old.query_row(a.kind,exe,row)
        old.verified(row)
        observations=[specified_observation(exe,c['property'],c['value']) for c in row['calls']]
        statuses=[old.specmod.assess(c,v) for c,v in zip(row['calls'],observations,strict=True)]
        return {**row,'live_native':observations,'live_status':statuses,'live_complete':all(x=='pass' for x in statuses)}
    with ThreadPoolExecutor(max_workers=a.workers) as pool:
        scored=list(pool.map(lambda r:score(native,r),selected))
        retained=list(pool.map(lambda r:score(native,r),retention))
        if a.baseline:
            baseline=a.baseline.resolve(strict=True)
            prior_digest=sha256(baseline.read_bytes()).hexdigest()
            candidates_for_delta=[r for r in scored if r['live_complete']]
            prior_scores=list(pool.map(lambda r:score(baseline,r),candidates_for_delta))
            assert prior_digest==sha256(baseline.read_bytes()).hexdigest()
            for after,before in zip(candidates_for_delta,prior_scores,strict=True):
                after['baseline_native_complete']=before['live_complete']
        else:
            prior_digest=None
    losses=[r['id'] for r in retained if not r['live_complete']]
    ready=[r for r in scored if r['live_complete']]
    print(f'{a.kind}: {len(ready)}/{len(scored)} native complete; {len(retention)-len(losses)}/{len(retention)} retained',flush=True)
    witness={}
    if a.chromium:
        chrome=a.chromium.resolve(strict=True)
        assert sha256(chrome.read_bytes()).hexdigest()==old.specmod.CHROME
        if a.kind=='specified':
            controls=old.specmod.authored()
            witness=old.specmod.chromium_run(chrome,ready,controls)
        else:
            controls=old.base.controls()
            old.base.s.HELPERS=old.base.m.HELPERS
            old.base.s.expected_name=old.base.name
            witness=old.base.s.chromium_run(chrome,ready,controls)
        for c in controls:
            w=witness[c['id']]
            assert w['complete_names'] and w['all_requests_expected'] and w['harness_status']==0
            expected=c.get('pass_expected',c.get('should_match'))
            assert (w['status']=='match')==expected
            if a.kind=='specified':
                passed=all(old.specmod.assess(call,old.specmod.native_query(native,(call['property'],call['value'])))=='pass' for call in c['calls'])
            else:
                ctx=json.dumps(c['context'],sort_keys=True,separators=(',',':')).encode()
                passed=all(old.base.assess(call,old.base.native_observation(native,call['property'],call['specified'],ctx))=='pass' for call in c['calls'])
            assert passed==expected
    for r in scored:
        r['fresh_chromium']=witness.get(r['id'],{'status':'not_run'})
    matches=[r for r in scored if r['live_complete'] and r['fresh_chromium']['status']=='match']
    valid_proven = {c['property'] for r in [*retained, *matches] if r['live_complete']
                    for c in r['calls'] if c['expected']}
    # Do not claim compatibility solely because both engines reject an
    # invalid-only fixture for a property Chromium might not implement.
    negative_only = [r['id'] for r in matches
                     if a.kind=='specified' and not {c['property'] for c in r['calls']} <= valid_proven]
    wins=[r['id'] for r in matches if r['id'] not in negative_only]
    assert sha256(native.read_bytes()).hexdigest()==digest
    result={'kind':a.kind,'revision':old.specmod.REVISION,'denominator':40514,'native_sha256':digest,
            'baseline_native_sha256':prior_digest,'chromium_sha256':old.specmod.CHROME if witness else None,
            'scope':sorted(scope),'admitted':len(scored),'retained_ids':[r['id'] for r in retained if r['live_complete']],
            'lost_prior_ids':losses,'negative_only_without_positive_proof':negative_only,'new_verified_ids':wins,'new_native_behavior_ids':[r['id'] for r in scored if r['id'] in wins and r.get('baseline_native_complete') is False],
            'reference_dispositions':dict(Counter(r['fresh_chromium']['status'] for r in scored)),'results':scored}
    a.out.write_bytes(gzip.compress(json.dumps(result,ensure_ascii=False,separators=(',',':')).encode(),mtime=0))
    print(f'{len(wins)} new verified; {len(losses)} retention losses',flush=True)

if __name__=='__main__':
    main()
