"""Roll exact script-off parser passes into the same cumulative tree ledger."""
import argparse
from collections import Counter
from copy import deepcopy
import hashlib
import json
from pathlib import Path

def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def main():
    p = argparse.ArgumentParser()
    for name in ('prior', 'proof', 'out'):
        p.add_argument('--'+name, required=True, type=Path)
    a = p.parse_args()
    prior_buf, proof_buf = a.prior.read_bytes(), a.proof.read_bytes()
    assert sha(prior_buf) == '9f1100ed107238c3de73ed00a5b42d3a5fba3c348a03136473ca642e81735e86'
    prior, proof = json.loads(prior_buf), json.loads(proof_buf)
    assert proof['retention']['original_records'] == prior['population'] == 1973
    assert proof['retention']['native_invocations'] == 8304
    assert prior['chromium_sha256'] == proof['chromium_sha256']
    assert prior['revision'] == proof['wpt_revision']
    result = deepcopy(prior)
    passed = []
    distinct = set()
    for row in proof['cases']:
        assert row['id'] not in distinct
        distinct.add(row['id'])
        old = result['uncredited_by_id'][row['id']]
        assert old == {'disposition':'outside_offline_parser_envelope','source_sha256':row['source_sha256']}
        if not row['all_match']:
            continue
        assert row['wpt_tree_sha256'] == row['chromium_tree_sha256'] == row['zig_tree_sha256']
        passed.append(row)
        del result['uncredited_by_id'][row['id']]
    result['prior_sha256'] = sha(prior_buf)
    result['native_proof_sha256'] = sha(proof_buf)
    result['native_sha256'] = proof['native_sha256']
    result['previous_verified'] = prior['current_verified']
    result['new_original_passes'] = len(passed)
    result['current_verified'] = prior['current_verified'] + len(passed)
    result['percentage'] = 100 * result['current_verified'] / result['population']
    result['remaining'] = dict(Counter(x['disposition'] for x in result['uncredited_by_id'].values()))
    result['proof_by_mode']['snapshot-parse-inert'] = passed
    result['scope'] = 'Pinned HTML tree diagnostics; inert parsing only. Excludes upstream/Chromium disagreements and cases requiring actual script execution.'
    assert len(result['uncredited_by_id']) + result['current_verified'] == result['population']
    a.out.write_text(json.dumps(result, indent=2, sort_keys=True)+'\n')
    print(f"{result['current_verified']}/{result['population']} ({result['percentage']:.2f}%), +{len(passed)}")

if __name__=='__main__':
    main()
