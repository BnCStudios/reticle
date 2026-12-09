# Checkpoint 47: 428 verified CSS WPT variants

**428 of 40,514 CSS variants (1.0564%)**, up **237**, including all
191 previously verified visual variants. This is still below the
1.5% target: **180 more verified variants** are needed to reach 608.
JavaScript remains at its separately published 6.7265%.

The added variants are **CSSOM specified-value tests**, not visual
reftests or computed-layout claims. They cover a bounded native Zig
specified-value parser and canonical serializer for 136+ property
grammars. The official original fixture bytes and official WPT helper
scripts run unchanged in the pinned Chromium reference; native applies
the same closed valid/invalid and serialized-value checks to the actual
Zig CSSOM API. The native verification also checks all accepted
canonical serializations round-trip. Native cannot score a fixture
whose syntax it does not support by pretending the value is invalid.

The pinned WPT revision is `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`.
The CSSOM lane considered the full 8,412 testharness variant inventory,
admitted 739 unchanged variants and verified 237 completely. 477
admitted variants were native-incomplete; 25 completed natively but
did not satisfy the WPT expectation in pinned Chromium and were not
counted. The original visual lane's combined native binary and
independent CSSOM probe have separate hashes and use the same native
source tree. Their disjoint IDs are combined once in the ledger.

Artifacts are under `zig-browser-compliance-v5/standards/goal-css47/`.
Run the Zig CSSOM unit and probe targets from `zig-browser-style`:
`zig build test-cssom cssom-probe`. The scored probe executable was
built with ReleaseSafe; 11/11 native unit groups and 4/4 intentional
Chromium/native controls passed. No additional production dependency.
