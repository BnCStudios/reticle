# HTML DOCTYPE metadata and compatibility modes

The tokenizer now retains the DOCTYPE name, public identifier, system
identifier and force-quirks state. Recovery handles missing whitespace,
quoted identifiers terminated by EOF or an abrupt closing delimiter, and
the separate bogus state after a complete system identifier. The tree
accepts only an initial declaration, leaving later doctypes inert and
ignored. Compatibility mode uses exact case-insensitive legacy identifiers
and prefixes, not broad vendor matches. Standards and limited quirks share
the existing standards-mode paragraph/table tree rule.

The opt-in observer returns DOCTYPE metadata and position alongside the
comment/instruction/element projection. Neither the observer nor the
engine resolves identifiers, fetches DTDs, or executes input. The Chromium
reference parses in a detached document with a closed input grammar, CSP,
and host lookup disabled. URL-like declarations are admitted only as
initial DOCTYPE identifiers; remaining bytes use the usual inert grammar.
Two reference CSS1Compat modes are independently distinguished by a
separate authored table-cell canvas fixture. It measures Chromium only;
it is not a claim about Zig CSS quirks implementation.

The full pin is 62 fixture blobs / 1,973 records. The adapter identifies
707 DOCTYPE-bearing or named DOCTYPE family records, compares 486, and
records all 221 exclusions. Metadata matches Chromium and upstream for
all 486; Chromium compatMode also matches for all 486. All 37 named
DOCTYPE cases pass whole-tree comparison. The broad tree still exposes four
existing search-element reference splits: Zig matches Chromium on two and
upstream on two. It misses neither when the two references agree.

Build the test frontend with ReleaseSafe and a portable CPU:

```sh
zig build-exe -O ReleaseSafe -mcpu baseline --dep dom \
  -Mroot=zig-browser-html-oracle-v6/src/doctype_oracle_v38.zig \
  -Mdom=zig-headless/src/dom.zig -femit-bin=doctype-oracle
python -B zig-browser-html-oracle-v6/tests/doctype_wpt.py --help
```

The baseline old normal tree runner is compared only on element/text
projection; it did not expose DOCTYPE metadata. The record coverage is
not additive to earlier lanes. Across the same audited report union,
12 of these 486 IDs are genuinely new (1,420 to 1,432 distinct IDs).

Reference: [WHATWG HTML initial insertion](https://html.spec.whatwg.org/multipage/parsing.html#the-initial-insertion-mode)
and [DOCTYPE tokenizer states](https://html.spec.whatwg.org/multipage/parsing.html#doctype-state).
