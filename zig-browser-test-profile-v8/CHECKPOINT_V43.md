# Checkpoint 43: 2.5% Test262 milestone exceeded

**1,511 of 53,832 standalone files (2.8069%), up 643 from 868.**
This is a cumulative lower bound against the complete pinned inventory of
Test262, not the pass rate of a small selected subset and not a claim of
overall Chromium parity. This checkpoint changes JS; it does not advance
the existing HTML or CSS scores.

| Evidence lane | Paired exact files | New IDs after deduplication |
| --- | ---: | ---: |
| Legacy primitive guards and closed direct helpers | 471 / 475 | 471 |
| String and UTF-16 | 78 / 80 | 12 |
| Primitive BigInt | 130 / 133 | 8 |
| Native Array methods | 152 / 152 | 152 |

The new-file denominator never shifts. The official source pin is
`169bb1606b2fa39589677883e833eb5ebf210cd9`. 294 support fixtures are
excluded from the standalone denominator. The comparison is Chromium
Headless Shell 158.0.8127.107 (SHA-256
`b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614`).
Only a Git-verified original fixture that passes every metadata-required
classic script mode on both engines can add to the numerator. Support
fixtures, skips, suite refusals, and authored controls add zero. Exact
intermediate classifications and duplicates are in the evidence.

## What actually changed

- Pure Zig can construct and throw real, transaction-owned branded Error
  objects. Within the supported direct-call scope it retains message and
  cause, identity, catch behavior, and formatting. The harness-only
  `Test262Error` binding is unavailable in production. A denied binding
  cannot cause host calls during argument evaluation. Each approved legacy
  test ran unchanged, including its failure branches. Deliberate failing
  controls verify those branches still throw in both modes.
- Native sparse arrays gained constructors and 15 common methods for
  search, copy, mutation, and string conversion. `indexOf` skips holes;
  `includes` sees them as undefined and finds NaN. Copying preserves holes
  and value identity where required. Selected borrowed methods accept
  bounded own-data array-like records. A failed operation cannot publish a
  partially updated heap. General prototype and descriptor semantics,
  callbacks and unbounded coercion are not in this slice.
- Strict/sloppy replays reconfirm the original 399 paths (795 modes)
  and the separately audited 34 direct-function paths (49 modes).
  The browser UI and network path have no new dependencies.

See the [ECMAScript Error objects specification](https://tc39.es/ecma262/multipage/fundamental-objects.html#sec-error-objects)
and [Array objects specification](https://tc39.es/ecma262/multipage/indexed-collections.html#sec-array-objects).
Run tooling and traces are in `zig-browser-compliance-v5/standards/goal-v43/`.
Closed admission and exact Git pin checks are deliberate; the adapters do
not give arbitrary Web content or scripts access to the fixture host.

## The road to 10%

3,873 more verified files to 10%, 25,405 to 50%. Prioritize general
first-class function values and lexical capture so array callbacks can
run unchanged. In parallel, implement real descriptors and prototype
lookup, then boxed primitive coercions. Correct lossless handling of
lone UTF-16 units remains necessary; four legacy files and two String
cases expose it here. Enrollment counts are not promises about how
many of those files the next engine build will pass.

## Regression and release gates

The final ReleaseSafe build reconfirmed **all 868 previously verified
paths**. The local native audit passed 73 Zig unit tests and 15 CLI tests,
including the AArch64 freestanding build. The styled-browser audit and
loopback journey passed 13 Zig and 39 integration checks. The exact native
standards executable SHA-256 was
`2b76120fb1b7e22f77fa32cef4d8d52f61b6cb4e33a7d586d131bd3f71193442`.
