# Exact Test262 bounded Array slice

The cohort inventories every pinned standalone built-ins/Array entry and
selects only complete source scripts accepted by a closed grammar. All
original bytes are read from the exact Git blobs. No source assertion is
translated or selected out of context; the paired reference detects the
whole expected assertion count independently in each required strictness
mode.

The accepted implementation scope is fixed native constructors/metadata and
scalar-to-own-data array operations. At native borrowed-method boundaries
the verifier admits only proven literal/local array receivers or bounded
ordinary own-data records for the read-only borrowed operations with VM
support. Prototype writes, computed method selection, getters/setters,
callbacks, unsupported descriptors and non-built-in harness includes are
excluded, even when another engine would accept them. Array-like lengths,
index keys, call arity and growth-capable loops are bounded. These results
do not establish general Array.prototype or Test262 conformance.

With the authoritative post-hardening v43 engine, the cohort adds 152 unique
upstream IDs over the prior 868. It ran 304/304 metadata-required modes in
both native Zig and pinned Chromium. The evidence separately includes
authored controls for alias mutation, sparse holes versus undefined/NaN,
relative indexing, slice/concat behavior, borrowed ordinary records, and
the failure of a deliberate incorrect assertion. Authored controls are
not counted as upstream passes.

Run array-wpt-v43.py --help for the replay paths. Use the sealed Test262
source repository, v41/v42 prior report artifacts, pinned Chromium launcher,
and the final Zig Test262 subset harness.
