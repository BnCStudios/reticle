# Checkpoint 27: the first Move 37 certificate

This opt-in milestone introduces `--certify-static` for scripts-off static
snapshots. It proves a narrow CSS **admission** claim before native paint,
not complete visual parity, CSSOM parity, or a security certificate.

* A conservative document index holds the class/ID anchors found in the
  static document, including hidden nodes. A rule is omitted only when
  **every** selector branch requires a positively absent anchor. It does
  not use negative tag evidence, since an HTML parser may imply tags.
  Ambiguous selectors, unhandled token paths, and potentially matching
  unsupported rules fail closed. The initial proof lane requires a
  standards doctype and refuses unproven feature queries and nested
  stylesheet scopes.
* The bounded declaration projector can admit a custom-only oversized rule
  without expanding all values into the old per-node resolver. It retains
  exact spellings, original order, duplicate priority, and the conservative
  closure of CSS `var()` dependencies, including inline declarations and
  fallbacks. A resolved but unsupported value (e.g. a color function)
  refuses the frame rather than substituting the wrong native default.
  See [CSS Custom Properties](https://www.w3.org/TR/css-variables-1/).
* Success includes the document and normalized stylesheet hashes, a
  bounded trace of absent-rule indices/offsets, and examined/retained
  declaration counts. Failure emits the blocking normalized rule and
  reason when available, on stderr only. The default uncertified profile
  keeps its prior behavior. Chromium is only the independent comparator.

## First real gate and limits

The miniature uses the **exact 117-declaration first rule from the
frozen Bootstrap stylesheet**, not a recreated subset. Zig projects
that roster to the three conservatively needed root declarations,
inherits `--bs-blue`, and paints the same 120×40 blue button as Chromium.
Another fixture adds an unsupported filter on an absent carousel: it
still paints. Move the filter onto the sidebar ancestor and Zig
refuses output rather than returning an unchanged button. Ambiguous
selectors, quirks and entity-encoded matching class controls also refuse.

The whole frozen Dashboard, with both real linked responses and intact
SRI, was rerun under the new mode. It still emits **no native frame**.
A full sheet references far more values than the miniature, and rule 1
still exceeds the admitted declaration shape after projection. The receipt
reports `DeclarationLimit` at normalized rule 1, not a false pass. This is
the first implementation of the accepted Move 37 plan, not a scalable
full cascade, and layout/table/inline SVG remain separate milestones.

## Reproduction

Five certified paint cases matched Chromium; seven main controls refused,
including the normal non-opt-in cap. Three additional controls refused
Chromium-visible computed color, feature-query and document-scope effects
rather than guessing. Native static shard replay (157 exact CSS pairs with
archived Chromium evidence) lost no previously paired pass. ReleaseSafe
also passed 34 existing loopback checks at 1 MiB stack, 34 Zig intake and
10 CLI intake tests, and 42 cascade tests with freestanding boundaries.

    zig build test-certified-css \
      -Dchromium=/path/to/pinned/chrome-headless-shell \
      -Dstyled-candidate=/path/to/zig-styled-browser \
      -Dbootstrap-css=/path/to/frozen/bootstrap.min.css

Third-party raw Bootstrap assets and reference images are not included
in this source archive. No new production dependency.
