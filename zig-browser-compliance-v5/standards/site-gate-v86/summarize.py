#!/usr/bin/env python3
"""Summarize scoped status without scoring refusals or treating flat frames as content."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('report', type=Path)
a = p.parse_args()
def read(path):
    return json.loads((a.report / path).read_bytes())
def stats(native):
    text = native['stderr']
    error = re.findall(r'^zig-styled-browser: (\w+)',text,re.M)
    stop = re.search(r'^CSS admission refused: normalized rule (\d+), byte (\d+): (\w+)',text,re.M)
    progress = re.search(r'^CSS admission progress: (\d+) rules admitted \((\d+) exact compact\), (\d+) proven absent;',text,re.M)
    scope = {k: native[k] for k in ('status','exit','stdout_bytes','requests')}
    if native['status']=='rejected':
        assert native['stdout_bytes']==0
    if error:
        scope['native_error']=error[-1]
    if stop:
        scope['rule'],scope['byte']=map(int,stop.groups()[:2])
        scope['css_error']=stop.group(3)
    if progress:
        scope['admitted'],scope['compact'],scope['proved_absent']=map(int,progress.groups())
    if native['status']=='rendered':
        scope['png_sha256']=native['png_sha256']
        scope['action_count']=native['action_count']
    return scope

pins=read('pins.json')
assert pins['verified_original_html']==pins['verified_chromium_references']==10
original=read('original-diff.json')
assert original['manifest_sha256']==pins['original_observations_sha256']
assert all(r['candidate']['status']!='error' for r in original['rows'])
assert len({r['url'] for r in original['rows']})==10
dashboard=[]
for width in (1280,390):
    data=read(f'dashboard-{width}/report.json')
    report=dict(url=data['url'],viewport=data['viewport'],chromium_png_sha256=data['chromium']['png_sha256'])
    for lane in ('baseline','candidate'):
        assert data[lane]['binary_sha256']==original[lane+'_sha256']
        report[lane]=stats(data[lane])
    if data.get('visual'):
        report['visual']=data['visual']
    dashboard.append(report)
three={}
for lane in ('baseline','candidate'):
    data=read(f'three-{lane}/report.json')
    assert not data['webgl_executed'] and data['zig']['binary_sha256']==original[lane+'_sha256']
    three[lane]=dict(url=data['url'],status=data['zig']['status'],
        known_opaque_black_exact=data['exact_rgb_equal'],webgl_executed=data['webgl_executed'])
result=dict(schema=1, scope='Exact archive regressions only; no web standards score.',
    binary_sha256={lane:original[lane+'_sha256'] for lane in ('baseline','candidate')},
    top_level=dict(verified_pins=pins, unchanged_statuses=original['unchanged'],
        candidate_status_counts=original['candidate_counts'],
        rejection_reasons=dict(Counter(r['candidate'].get('reason') for r in original['rows'] if r['candidate']['status']=='rejected')),
        urls=[dict(url=r['url'],candidate=r['candidate']) for r in original['rows']]),
    linked_dashboard=dashboard, linked_script_disabled_three=three)
print(json.dumps(result,indent=2))
