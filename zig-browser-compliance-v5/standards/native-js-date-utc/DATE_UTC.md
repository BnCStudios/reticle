# Clock-free Date core

The native VM now gives real Date objects a separate, transaction-owned
DateValue slot. Explicit numeric construction and Date copying, branded
prototype checks and same-realm newTarget follow ordinary JS ownership.
Date.UTC and UTC reads/setters use bounded Gregorian arithmetic and
TimeClip, not the computer's time or a C library. ISO output handles
extended years, the actual clipping fence, negative midnight, and invalid
dates. Native Date is mutable even when its ordinary properties are
controlled; the internal slot is not a user property.

The Date prototype itself is ordinary and unbranded. Coercion preserves
the Date constructor's default hint, ordinary getter/attribute receiver,
IEEE evaluation order, and setter snapshot before observable argument
conversion. Date.UTC supports normalized out-of-range components where
the reference does, rather than clipping each input before evaluation.

No Date.now, ambient current time, valid local-time formatting, local
components or Date.parse support. Current-time and unsupported local
operations are not replaced with fabricated UTC, an assumed time zone,
or a clock at the epoch. Eight control scripts keep that boundary visible.
RegExp and Promise behavior are unchanged.

The same untouched Test262 originals passed in each required native and
offline pinned Chromium mode: 191 Date originals and 39 Date-backed Object
originals, for 230 genuine fixes (460 modes). No additions are merely
pre-existing baseline credit. Thirteen authored cases, 92 matching
assertions, and the eight boundary controls earn no Test262 credit.
The ABI and prior 11,721-original ledger remain independently checked.
The resulting numerator is 11,951 against the fixed 53,832 denominator.

Reference: [ECMA-262 (2026), Date Objects](https://tc39.es/ecma262/2026/multipage/numbers-and-dates.html#sec-date-objects) and the pinned Test262 originals;
the actual browser reference is Chromium Headless Shell 158.0.8127.107,
not a Node interpretation or source-modified fixture.
