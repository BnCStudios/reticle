# CSSOM checkpoint 56

This is specified/computed CSSOM evidence, not evidence of scroll snap,
font shaping, anchor placement, selection, or border/clip painting.

## Native semantics

- Physical border longhands/shorthands share the color, line-style and
  length grammars. Quad components compact only when equivalent. The
  parser recognizes case-insensitive keywords and preserves invalid vs
  unsupported, including an all-default shorthand whose empty CSSOM
  serialization the standalone round-trip transport cannot represent.
- Physical scroll margins accept signed lengths without percentage;
  physical scroll padding accepts nonnegative length-percentage or
  `auto`. Computed probes resolve font-relative units, preserve real
  percentages and compact identical sides. The logical grammar remains
  independent, and unproved stateful combinations refuse.
- Legacy `clip: rect()` has four edges via either all-comma or the
  legacy all-space list, correctly keeping signed units and `auto`.
  Computed edge lengths resolve with the target's actual font context.
- Specified scrollbar/accent colors, plain caret colors,
  legacy clip syntax, hyphenation strings with CSS escapes, OpenType
  named font alternates, dashed anchor names/scopes, and text decoration
  shorthand have separate typed grammars. No URL or resource fetch was
  added. The newer two-color caret pair is unproved in pinned Chromium.

## Verification

ReleaseSafe `cssom_values.zig` tests: 43/43. ReleaseSafe
`cssom_computed.zig` tests: 54/54. All specified probes require stable
native round-trip serialization for their valid outcome.

The included replay scripts use only complete original pinned WPT URL
variants and the archived official helper files. They verify Git blob
and content SHA, re-extract all calls, require native completion, then
run unchanged original bytes on exact SHA-pinned Chromium Headless
Shell with its ordinary sandbox, test harness completion and a closed
loopback request roster. A negative-only original is credited only if
positive proof exists for that property. Predecessor native scores
serve as regression guards, not new Chromium evidence. The computed
lane confirms `/css/css-masking/parsing/clip-computed.html` and
147/147 prior computed variants.

The specified lane produces 22 new original passes, each a demonstrated
change from checkpoint 55, and retains 471/471 prior specified cases.
Among the 268 previously uncredited variants in the closed specified
roster, 121 completed natively. The Chromium run yielded 45 matches
and 76 reference gaps; 23 of the 45 are withheld for lack of positive
proof. The other 147 variants did not complete natively and were not
run against Chromium in this pass. These 23 newly verified URLs from
the specified and computed lanes are distinct.

The bundled gzip reports are the final integrated-probe replays of
all 23 winner URLs; the broader discovery dispositions above are from
the preceding full-roster pass with identical CSSOM source. Replay
specified from the corpus workspace with
`replay-cssom-specified.py --corpus-root "$PWD" --ledger PREVIOUS_LEDGER --native SPECIFIED --baseline PREVIOUS_SPECIFIED --chromium CHROMIUM --output REPORT.json.gz`.
Replay computed with
`CSSOM_CORPUS_ROOT="$PWD" python replay-cssom-computed.py --kind computed --ledger PREVIOUS_LEDGER --native COMPUTED --baseline PREVIOUS_COMPUTED --chromium CHROMIUM --out REPORT.json.gz`.
Both support `--known-report` to recheck only the new exact winner
URLs while retaining previously credited native cases.
