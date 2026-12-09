# Inert HTML processing-instruction oracle

Valid HTML processing instructions now have a distinct token and opt-in
diagnostic tree node. Targets retain case; their grammar admits ASCII
letters or underscore first, then ASCII letters/digits, underscore and
hyphen. Invalid or reserved xml/xml-stylesheet spellings recover as bogus
comments. The data-state implementation handles both terminators, retains
nonterminal question marks, normalizes CR/CRLF and Chromium's NUL replacement,
and discards incomplete valid instructions at EOF. Instruction spellings
inside RCDATA or other text states stay literal.

The independent observer models these nodes as inert metadata. It reports
targets and data alongside normal tree rows and uses the same ordered
placement as comments: document boundaries, current element, column/table
contexts, foreign elements and inert template contents. The usual DOM
projection still excludes metadata and does not route anything to a
stylesheet loader, evaluator, renderer, or network stack. The separate
comment observer no longer mistakes valid instructions for comments.
XML parsing and enabling any processing-instruction side effects are
outside this work.

The replay verifies 62 Git blobs and 1,973 parser fixture records, enrolling
122 of 124 processing-instructions.dat fixtures plus all 8 other safe
pinned document cases containing literal PI openers. Script and style cases
remain excluded. The attribute-free noscript case is inert under detached,
scripting-disabled DOMParser. A CSP limits the local reference harness
to its own nonce script; no upstream script is executed.

Build the v37 opt-in runner as an independent ReleaseSafe test frontend:

```sh
zig build-exe -O ReleaseSafe -mcpu baseline --dep dom \
  -Mroot=zig-browser-html-oracle-v6/src/instruction_oracle_v37.zig \
  -Mdom=zig-headless/src/dom.zig -femit-bin=instruction-oracle
python -B zig-browser-html-oracle-v6/tests/instruction_wpt.py --help
```

The v36 comment observer serves as the baseline; it reveals previous bogus
comment recovery but does not know how to represent genuine instructions.
The comparison is a separate metadata dimension, not additive to the
frozen element/text document-case denominator.

Reference: [WHATWG processing instruction states](https://html.spec.whatwg.org/multipage/parsing.html#processing-instruction-open-state).

Observed results: named family 38/122 to 122/122, other pinned cases 4/8
to 8/8, and 12 authored holdouts 3/12 to 12/12 against Chromium. All 130
admitted pinned cases also match upstream. The two excluded cases are
not counted as passes.
