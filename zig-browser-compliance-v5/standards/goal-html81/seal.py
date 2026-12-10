"""Bind eight original parser-only flag probes to the unchanged default ledger."""
import argparse,collections,hashlib,json
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
for name in ('prior','native','output'):p.add_argument('--'+name,required=True,type=Path)
a=p.parse_args()
sha=lambda b:hashlib.sha256(b).hexdigest()
prior_bytes=a.prior.read_bytes(); proof_bytes=a.native.read_bytes()
assert sha(prior_bytes)=='2b39db3971b759d4d3255bb06e2e4c5d9d389cfca484a21798481ce4b7829e71'
prior=json.loads(prior_bytes); proof=json.loads(proof_bytes)
assert prior['revision']==proof['revision'] and prior['chromium_sha256']==proof['chromium_sha256']
assert proof['default_records']==prior['population']==1973 and proof['byte_identical_default_invocations']==6331
assert proof['script_body_observed_without_execution'] and proof['resource_attributes_remained_inert_without_loopback_requests']==3
ordinary=prior['verified_source_sha256_by_id']; still_uncredited=dict(prior['uncredited_by_id']); gained={}
for row in proof['native_chromium_upstream']:
 key=row['id']; fail=still_uncredited.pop(key)
 assert fail['disposition']=='scripting_enabled_not_scored' and fail['source_sha256']==row['source_sha256']
 assert row['native_chromium_upstream']=='all_match'
 assert key not in ordinary and key not in gained
 gained[key]={k:row[k] for k in ('source_sha256','tree_sha256')}
assert len(ordinary)==1933 and len(gained)==8 and len(ordinary)+len(gained)+len(still_uncredited)==prior['population']
counts=collections.Counter(x['disposition'] for x in still_uncredited.values())
assert counts=={'reference_split':17,'scripting_enabled_not_scored':6,'outside_offline_parser_envelope':9}
doc=dict(revision=prior['revision'],prior_sha256=sha(prior_bytes),native_proof_sha256=sha(proof_bytes),chromium_sha256=proof['chromium_sha256'],native_sha256=proof['candidate_sha256'],scope='Pinned HTML tree construction, two inert parser-mode observation profiles. Does not execute page scripts or load resources.',population=prior['population'],current_verified=1941,percentage=1941/1973*100,previous_verified=1933,new_original_passes=8,proof_by_mode={'default_inert':{'verified':1933,'source_receipt':'retained byte-exact CLI outputs','verified_source_sha256_by_id':ordinary},'scripting_flag_enabled_inert':{'verified':8,'source_and_tree_sha256_by_id':gained}},remaining=dict(counts),uncredited_by_id=still_uncredited)
a.output.write_text(json.dumps(doc,indent=2,sort_keys=True)+'\n')
