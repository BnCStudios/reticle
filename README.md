# Checkpoint 45: 6.73% of the pinned standalone Test262 suite

**3,621 of 53,832 files (6.7265%), up 1,187 from 2,434.**
This exceeds the requested 6.5% threshold (3,500 files) by 121.
All 2,434 previous files retained in 4,823 exact native mode reruns
against the same pinned Chromium observations. The 294 support fixtures
are not in the denominator. There is no change to the HTML or CSS
scores in this JavaScript checkpoint.

| Paired lane | Files passing all required modes | Unique new files |
| --- | ---: | ---: |
| Descriptors, prototypes, enumeration | 832 / 879 | 830 |
| Arrays including synchronous Array.from | 811 / 822 | 273 |
| String methods | 61 / 70 | 61 |
| Number decimal formatting | 23 / 23 | 23 |

Each new score ID is verified against its original pinned Test262 Git
blob with every metadata-required classic mode. Counts exclude authored
checks and unsupported cases. Chromium Headless Shell 158.0.8127.107
is the paired reference; the Test262 pin remains
`169bb1606b2fa39589677883e833eb5ebf210cd9`. The final ReleaseSafe
standards executable SHA-256 is
`b03a9292c2b94b6e2859deadcc2ce413a95626507ca9647051ee9bc0a85bc6b4`.
Source-verified union, reference diagnostics and exact enrollment are
in `zig-browser-compliance-v5/standards/goal-v45/`.

New native features include own writable/enumerable/configurable data
descriptors, sealed/frozen objects, prototype chains and inheritance,
array length rules, synchronous Array.from, several Array mutation/copy
methods, literal String splitting/replacement and Unicode default
casing, and binary64-based Number decimal formatting. The isolated
test harness executes real callbacks for exact branded assert.throws
checking without handing out VM objects. Generic accessors, asynchronous
iterables, arbitrary borrowed mutators, and cross-realm behavior remain
outside this verified scope.

ReleaseSafe passed 114 Zig tests, 16 public CLI tests, the AArch64
freestanding gate, 13 styled-runtime Zig tests, 37 loopback/CLI tests,
and three browser journeys. The native runtime is still pure Zig.

**1,763 more files to 10%; 23,295 more to 50%.** Remaining unsupported
cases in each admitted lane are preserved in the reports. Separate
staged accessor and extended Math work is not counted here.
