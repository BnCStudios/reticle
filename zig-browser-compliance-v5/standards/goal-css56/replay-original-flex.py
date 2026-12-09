#!/usr/bin/env python3
"""Recheck a fixed list of unchanged, content-pinned WPT flex reftests."""
import argparse
import concurrent.futures
import importlib.util
import json
from pathlib import Path

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--source-root',type=Path,required=True)
    p.add_argument('--census',type=Path,required=True)
    p.add_argument('--candidate',type=Path,required=True)
    p.add_argument('--baseline',type=Path,required=True)
    p.add_argument('--output',type=Path,required=True)
    args=p.parse_args()
    st=args.source_root.resolve()/'zig-browser-compliance-v5/standards'
    spec=importlib.util.spec_from_file_location('checkpoint_helper',st/'goal-css55/html-ahem-proof.py')
    helper=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(helper)
    h, w, m=helper.h,helper.w,helper.m
    c=args.candidate.resolve(strict=True)
    b=args.baseline.resolve(strict=True)
    c_sha,b_sha=m.digest(c),m.digest(b)
    assert m.digest(m.CHROME)==m.helper.CHROME_SHA
    previous=json.loads(args.census.read_bytes())
    assert previous["revision"]==w.REVISION and previous["denominator"]==40514 and previous["inventory_sha256"]==m.helper.PIN
    old=json.loads((st/'goal-css55/release-css-progress.json').read_bytes())
    expected=(set(previous['new_verified_ids'])-set(old['verified_urls']))
    rows=[{k:v for k,v in row.items() if k not in {'native','preflight','disposition','chromium','resource_evidence'}}
          for row in previous['results'] if row['url'] in expected]
    assert set(r['url'] for r in rows)==expected
    blobs=w.git_blobs(m.GIT)
    def compare(row):
        row['baseline_native']=helper.recovered_native(b,row,blobs,False)
        row['native']=helper.recovered_native(c,row,blobs,False)
        return row
    h.original=helper.source
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        list(pool.map(compare,rows))
    h.chromium(rows,blobs)
    dispositions={r['url']:[r[k]['status'] for k in ('baseline_native','native','chromium')] for r in rows}
    passes=sorted(r['url'] for r in rows if r['native']['status']==r['chromium']['status']=='pass')
    assert m.digest(c)==c_sha and m.digest(b)==b_sha
    report=dict(revision=w.REVISION,denominator=40514,inventory_sha256=m.helper.PIN,
                chromium_sha256=m.helper.CHROME_SHA,native_sha256=c_sha,baseline_sha256=b_sha,
                baseline_comparison=dispositions,new_verified_ids=passes,results=rows)
    w.write_json(args.output,report)
    print(dispositions, flush=True)
    return len(passes)!=len(rows)

if __name__=='__main__':raise SystemExit(main())
