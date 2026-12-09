"""Reconstruct the 5,384 file no-harness v61 ledger from archived progress records."""
import argparse
import hashlib
from importlib.util import spec_from_file_location,module_from_spec
import json
from pathlib import Path

PIN="169bb1606b2fa39589677883e833eb5ebf210cd9"
EXPECTED_SHA="da6f23d8d77968124d7e5ad7a9e2f1de57f98c57234de729821cd44dd4696195"

p=argparse.ArgumentParser(description=__doc__)
p.add_argument("--standards",type=Path,required=True)
p.add_argument("--output",type=Path,required=True)
a=p.parse_args()
base=a.standards.resolve()
seal_spec=spec_from_file_location("v48_exact_seal",base/"goal-v48/seal-js-progress.py")
seal=module_from_spec(seal_spec);seal_spec.loader.exec_module(seal)
no_harness=json.loads((base/"goal-v48/release-js-progress-no-harness.json").read_bytes())
assert no_harness["verified"]==5384 and no_harness["standalone"]==53832 and no_harness["pin"]==seal.PIN==PIN
ids=seal.prior_ids()
ids.difference_update(no_harness["excluded_harness_self_tests"])
ids.update(i for lane in no_harness["lanes"].values() for i in lane["added_ids"])
encoded=json.dumps(sorted(ids)).encode()
assert len(ids)==5384 and not any(i.startswith("test/harness/") for i in ids)
assert hashlib.sha256(encoded).hexdigest()==EXPECTED_SHA
a.output.write_bytes(encoded)
