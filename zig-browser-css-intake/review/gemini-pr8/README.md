# Reviewing and reconciling Gemini PR #8

This preserves Gemini’s independent native source work for the callout,
sidebar, footer, and bottom bar, and its bounded ring parser. The four
section readers now take the same Node type as production HTML, not a
parallel copy of the Steps node tree. The callout adapter separates CSS
grid cells from the icon and inline anchor's used ink, which can extend
outside a centered cell. These modules do not make unsupported styles,
sources, or effects admissible to the normal snapshot path.

The newer source-owned Steps grid, mixed text measurement, generated
ASCII fragments and exact heading-link policy are kept. The draft’s
parallel Steps collector, coordinator and paint plan are not installed;
their older callbacks neither supply native glyph/material payloads nor
prove clip and action ownership. The ring parser has no default cascade
caller. Rendering the unchanged original Tailwind page is not completed
by this reconciliation.

Run the focused tests on the merged sources:

```sh
(cd zig-browser-css-intake && zig build test-gemini-sections -Dself-hosted-native=true -Doptimize=ReleaseSafe)
(cd zig-browser-style && zig build test-ring-shadow-stack -Dself-hosted-tests=true -Doptimize=ReleaseSafe)
bash zig-browser-css-intake/review/gemini-pr8/replay_callout.sh "$UNCHANGED_ARCHIVED_TAILWIND_HTML" "$(command -v zig)"
```

The last gate checks the real source digest and parses the untouched HTML
with the native DOM module. Its geometry unit supplies independently
observed inputs, and checks the cell layout separately from ink and
interaction. It is not a native full-page frame or a paint comparison.
The linked archive inputs remain outside Git.
