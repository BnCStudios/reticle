"""Merge newly verified original IDs without labelling raw differential full historical scoring."""
import json,gzip,hashlib
from pathlib import Path
b=Path(__file__).resolve().parent
sha=lambda x:hashlib.sha256(x).hexdigest()
prior_raw=(b/'prior.json.gz').read_bytes(); r=json.loads(gzip.decompress(prior_raw)); old=set(r['verified_paths'])
proof_raw=(b/'exotic-construction-and-array-pinned-replay.json').read_bytes(); p=json.loads(proof_raw);new=set(p['new_both_mode_passes'])
delta_raw=(b/'retention.json').read_bytes();d=json.loads(delta_raw)
assert p['prior_8020_ledger_sha256']==d['prior_sha256']==sha(prior_raw)
assert r['revision']==p['revision']==d['source_commit'] and d['changes']==[] and d['population']==len(old)==8020
assert p['binaries']['candidate']==d['candidate_sha256'] and p['binaries']['baseline']==d['baseline_sha256']
assert p['chromium_sha256']==r['chromium_sha256']
assert new and not (new & old) and not p["lost_both_mode_passes"]
for id in new:
 rows=[x for x in p['results'] if x['path']==id]
 assert sorted(x['mode'] for x in rows)==['sloppy','strict']
 assert all(x['candidate_match'] and not x['baseline_match'] for x in rows)
scope="New IDs freshly paired against Chromium, both required modes. All previously verified original IDs carried from the archived ledger, with no output drift under a simple exact-raw CLI replay; not a fresh run of all original per-cohort scoring harness modes."
out={
 'revision':r['revision'],'chromium_sha256':r['chromium_sha256'],'previous':len(old),'added':len(new),'added_modes':len(new)*2,
 'prior_ids_raw_differential':d['population'],'prior_raw_mode_differential':d['modes'],'prior_raw_diagnostic_changes':len(d['changes']),
 'prior_raw_diagnostic_successes':d['counts']['old_error:None'],'prior_ledger_sha256':sha(prior_raw),
 'raw_differential_sha256':sha(delta_raw),'new_evidence_sha256':sha(proof_raw),
 'native_test_harness_sha256':d['candidate_sha256'],'population':r['population'],'verified':len(old|new),'pct':len(old|new)*100/r['population'],
 'verified_paths':sorted(old|new),'new_paths':sorted(new),'scope':scope
}
(b/'release-js-v86.json.gz').write_bytes(gzip.compress(json.dumps(out,sort_keys=True,separators=(',',':')).encode()+b'\n',mtime=0))
print({k:out[k] for k in ('verified','population','pct','previous','added','prior_raw_mode_differential')})
