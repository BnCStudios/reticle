# JavaScript: Object.prototype.valueOf

Thirteen exact unmodified Test262 originals newly match pinned Chromium
in both required modes. First-class builtin dispatch and modeled primitive
wrapper receivers now honor their distinct value-of behavior. This change
does not claim every primitive wrapper or coercion path is complete.

The previous 7,113 verified original IDs were carried forward; 14,091
raw native diagnostic mode invocations were byte-identical to the earlier
engine, including 439 raw modes that require their original historical
harnesses to score. No output in those raw modes is newly counted. The
combined exact ledger is **7,126/53,832 (13.24%)**. ReleaseSafe unit
suite: 164 passing. Cross-compilation was not verified.

Reproduce with both exact source revisions staged physically under
`baseline/src` and `candidate/src` in a scratch copy of this directory.
Copy the predecessor pinned original ledger from
`../goal-js77/release-js-v77-retention.json.gz` into that scratch
directory as `prior.json.gz`. The repo-local pinned Test262 source,
Chromium reference, and helper paths must be available under the
workspace path passed to these scripts. Use `bash build.sh WORKSPACE`,
`python replay.py WORKSPACE`, `python retention.py WORKSPACE`, and
`python seal.py`. No production dependencies are added.
