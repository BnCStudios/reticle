# Checkpoint 20: size snapshot scratch by the actual document

## Root cause and fix

The strict HTML parser used by the desktop snapshot rejected four saved pages
before the style, layout, or agent-action layers ran. After the parser's
1,024-element-and-text-node threshold, the measured full tree sizes were
1,443, 1,470, 2,488 and 2,799. The old attempted offset, prefix node kinds,
depth and width are recorded in the sanitized offline diagnostic; original
site input bytes are not packaged or loaded in Chromium.

The desktop snapshot now admits at most 4,096 element and text nodes.
Style visibility, sibling indexing and state arrays are sized only to the
validated document and allocated through the caller. The byte and depth
limits, attribute budget, stable and scripted tree capacities, text color
runs, layout blocks, action and paint limits did not increase. OOM and
over-limit inputs leave the previous frame intact. No new dependencies.

The same four inputs advanced to **UnsupportedExternalStylesheet**, not to a
render. This is an intentional offline boundary, not a test that deleted
styles. Three inputs contain only same-origin stylesheet links; GitHub's
saved HTML also needs cross-origin resources and policy handling. That tag
inventory is not a list of verified loads or a browser-level resource test.
No stored HTML was exchanged or published and no live sites were rerun.

## Verification

- Six equal-byte (57,500-byte) owned fixtures compare pinned Chromium and
  the old and new Zig builds. Four accepted cases match actual color,
  button geometry and text; the two capacity denials reject without a
  partial frame by design. The old build rejected both wide accepted cases.
  The parser counts source-backed element/text nodes, which are not the
  same as Chromium's document tree including implied elements.
- Native tests cover prior-frame preservation at exact-cap+1 and allocation
  failures across a document beyond the old cap. HTTP tests exercise
  equal-size wide/deep success plus one-over limits. Stable actions retain
  their prior bounds and their pinned Chromium interaction comparison.
- The same pinned WPT/Test262 regression scope is evaluated independently;
  offline diagnostics and owned capacity checks are not counted as spec
  passes.

## Broader CSS evidence

Two new full shards (10 and 11) add 276 exact pinned WPT leaf reftest pairs
to the executed inventory. Four match the upstream rendering relationship
in both browsers; Zig returns explicitly unsupported on the other 272.
Across the cumulative sealed inventory, 1,808 of 4,716 eligible pairs
have been run, with 54 paired matches. Shards 1–7 retain v18 results, 8–9
retain v19 results, and 0, 10 and 11 ran on v20. This is neither a re-run
of the older shards nor an overall CSS compliance percentage.

## Reproduce the owned capacity profile

From this directory, using Zig 0.17.1:

    zig build test-document-nodes -Dchromium=/path/to/chrome-headless-shell       -Dstyled-baseline=/path/to/v19/zig-styled-browser       -Dstyled-candidate=/path/to/v20/zig-styled-browser

The browser acquisitions and SVG test tooling are not production dependencies.
For saved-page diagnosis only, copy the HTML oracle source files and dom.zig
to a disposable directory, apply saved-node-probe-v20.patch there, and build
the probe (Zig ReleaseSafe, baseline CPU) with the standard dom import. Use
saved_node_limits_v20.py with the locally held captures and both binaries.
This changes no production parser and publishes no source from the sites.
