# Deterministic ECMA-262 Date Time String Format

The runtime source is based on the published UTC Date implementation at
`c1b43c2`, unchanged in its successor `99be767`. This is a language fixture
receipt, not a claim about archived page rendering or general Date parity.

The source uses one narrow ASCII grammar, shared by Date.parse and string
construction. It admits year, year-month and whole-date UTC forms; standard
reduced time precision; explicit Z or signed HH:mm time-zone offsets; expanded
years with a signed six-digit magnitude; midnight rollover; and final TimeClip
after converting wall time to the actual UTC instant. Parsing and wrapping a
string share calculations without sharing coercion hints: Date.parse performs
ToString, while the constructor still performs default ToPrimitive and dates
with DateValue still copy the slot first.

Results distinguish admitted UTC milliseconds, determinate invalid ISO date-
time / out-of-range instant, held wall time without an offset, and held legacy
or nonconforming input. A missing offset is not UTC for date-times. Do not trim
or reinterpret such strings because that can change the time-zone semantics.
The ISO form with negative-zero expanded year and explicit time is invalid;
date-only -000000-01-01 is held because Chromium falls through to local legacy
behavior. No bare-number heuristic, slash dates, RFC/GMT legacy formats,
compact offsets, normalized lowercase separators, more or fewer fractional
digits than the standard, clocks, or time-zone data added in this patch.

Primary normative passages:
* [ECMA-262 (2026) §21.4.1.32 Date Time String Format](https://tc39.es/ecma262/2026/multipage/numbers-and-dates.html#sec-date-time-string-format)
* [§21.4.1.32.1 Expanded Years](https://tc39.es/ecma262/2026/multipage/numbers-and-dates.html#sec-expanded-years)
* [§21.4.3.2 Date.parse](https://tc39.es/ecma262/2026/multipage/numbers-and-dates.html#sec-date.parse)

The pinned Chromium binary checked 51 input strings in each of two offline
contexts (Los Angeles and Kathmandu). The positive maximum and negative
minimum can each be valid only after accounting for signed offset, while an
extra millisecond makes each invalid. Both proof layers distinguish date-only
UTC from offset-free local date-time and include known legacy divergences.

The receipt contains the raw mode observations for all 21 original IDs, the
derived new-ID roster, all seven authored programs with 50 agreed assertions,
ten explicit scope refusals, and the retention result for the exact 11,951
previously credited originals. The full predecessor roster is inherited from
the UTC Date receipt without duplicating it. Each new credit requires every
original required mode to pass natively and in the pinned Chromium; neither the
oracle nor native fixture tests change source assertions. Run
`python3 verify_receipt.py` to check the artifact hashes, exact IDs, mode results
and unchanged historical source chain. That script does not build the engine.
