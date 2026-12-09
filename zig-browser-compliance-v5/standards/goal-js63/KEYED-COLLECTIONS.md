# Bounded keyed-collection runtime

This is a pure-Zig change to the frozen v62 VM. The source is Git blob
`5024da91ef56b9c8e6caa6907de4d0b0ed417917`, and the unchanged Test262
harness built with exact local Zig 0.17.1 ReleaseSafe is
`bac863e655d6fd22a5cdb1e88b4509a2bcab105c04b175ce5b136ab8339893a1`.

- Implements Set union, intersection, difference, symmetric difference,
  isDisjointFrom, isSubsetOf, and isSupersetOf. The Set-like protocol
  reads and coerces size before getting has and keys; follows the
  appropriate size-selected branch; snapshots difference and union
  where specified; and follows insertion serials for live traversal.
  Uses genuine SameValueZero keyed membership and propagates admitted
  user exceptions. Early exits close ordinary iterators when required.
- Implements ordinary Map/Set iterator next, keys, values and entries,
  with separate iterator brand and sticky completion. Built-in collection
  iteration interoperates with array spread / for-of and current Map/Set
  construction. It does not claim custom Symbol.iterator, generator,
  Proxy, arbitrary function-as-object, or full prototype realm support.
- Implements Map getOrInsert and getOrInsertComputed. Computed callback
  validity is checked before reading an existing key, negative zero
  is canonicalized, and a callback insertion is found again and updated
  without reordering it.
- 161/161 native VM units, including order-sensitive algebra, explicit
  accessor / iterator close, and computed callback re-entry checks.

## Original-file evidence

The exact pinned subtree census is 219 original standalone files
(437 modes after applying one onlyStrict record). Chromium 158.0.8127.107
passed every required mode. Exact frozen v62 passed zero whole files in
this cohort. The candidate passes 89 whole files (177 modes): 73 Set
and 16 Map. Of the 89, 65 match explicit assertion counts and 24 use
the existing bounded native property-helper adapter against the real
pinned Chromium helper. Source fixtures are unchanged, and all 89 are
disjoint from the 6,456 release-ledger paths. The other 130 are not
passes, including unsupported generators/objects, helper calls and
bounded allocations. No authored checks add score.

The exact candidate retained all 6,456 prior non-harness passes:
5,018 original historical roster paths (9 helper self-tests excluded
from the release score), the 375 v48 additions, and the 99 URI + 973
closed v62 additions. Total historical mode re-executions including
the raw self-tests: 12,868; zero gaps.

- `keyed-pinned-replay.json.gz`: test and helper identities and final
  paired results for all 219 originals.
- `replay-set.py`: standalone collection-census reproducer.
- `prior-5018.json`, `prior-v48-added.json.gz`,
  `prior-v62-cohorts.json.gz`: exact historical retention reports.
- `retain-v62-cohorts.py`: v62 added-roster replayer from its published
  historical ledger and paired evidence.
