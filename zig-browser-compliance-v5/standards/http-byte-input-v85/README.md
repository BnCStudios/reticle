# Production HTTP byte-to-render integration

The existing styled-browser HTTP snapshot can now opt in to bounded HTML byte
decoding, without changing the default or the other entry points:

```sh
zig-styled-browser PORT --http-html-bytes --certify-static --standards-body-flow \
  --document-path /fixture.html
```

The port is the **existing fixed loopback replay port**, not a destination
hostname. The response keeps its exact delivered body until after the Sluice
status, framing, MIME and content-coding gates. The opt-in streaming callback
copies the charset value into bounded caller-owned storage before header
scratch expires. It refuses ambiguous duplicate media-type or charset
information, invalid parameter syntax and duplicate content-coding headers.
The producer source remains byte-for-byte unchanged.

The native v84 codec uses BOM before usable transport charset, then bounded meta
prescan and explicit Windows-1252 fallback. Both raw and decoded bytes retain
their existing 1 MiB ceiling. No file input, page-script execution, session
navigation, network authority expansion or parser-time restart is enabled.
This path cannot be combined with scripted, stable action, local-journey,
stdin, recovery, XHTML, or activation profiles.

For linked CSS, the same zero-offset `@charset "UTF-8";` encoding preamble
already known to the strict loader accepts ASCII case variation **in the
canonical encoding label** under this specific mode. It is removed only
after validation and SRI over the exact delivered CSS bytes. Opposite encodings,
aliases and misplaced declarations do not skip the existing refusal path.
Unproved non-ASCII linked bytes with a non-UTF-8 document fallback are rejected.
The CSS stage does not guess a different encoding.

## Verification

- **8/8 full-frame pixel matches** against pinned stock Chromium for authored
  HTML served over real HTTP. These exercise transport, UTF-8/UTF-16LE/BE BOM,
  ISO-8859-15 meta prescan, fallback, unknown charset fallthrough, and inclusion
  of the linked CSS preamble in the integrity digest. Native parse/layout accepts
  exact independently decoded UTF-8 document SHA, and screenshots come from the
  active native renderer's SVG, not substitute page markup.
- **11/11** exact original WPT HTML byte-stream responses now decode through the
  production HTTP renderer entry point with the same encoding as Chromium.
  Each original linked stylesheet, including its UTF-8 preamble, was fetched
  with original bytes. Chromium passed the original width assertions. The native
  renderer now gets beyond the CSS preamble, then refuses the original HTML text
  at `UnsupportedTextEntity` in all 11. **No original native site or WPT layout
  frame is credited.** No new HTML/Encoding suite-count credit follows.
- **19** original/default HTTP result capsules stayed byte-identical to v84
  (19 inputs include the authored witnesses). **19** negative controls covered
  bad or ambiguous transport metadata, CSS proof, redirect, original unstripped
  SRI, two size limits, and option/mode validation. No page script was requested
  from any native run. Both transport ReleaseSafe tests pass.

Run the bundled replay with absolute paths to two native styled-browser
executables, the pinned WPT checkout, and pinned Chromium 158.0.8127.107.
The canonical build is `zig build` in the styled runtime module. Custom
`zig build-exe ... -Mroot=src/main.zig` must add `--dep browser_tree` before
defining the root, reusing its existing transitive module graph.

```sh
python3 -B run_loopback.py --wpt "$WPT" --chromium "$CHROMIUM" \
  --baseline "$V84_RENDERER" --native "$ZIG_RENDERER" --out proof.json
```

The runner reuses the unchanged v84 Encoding test support adjacent at
`../goal-html84` for Git-blob pin checks and the isolated Chromium fixture
driver. Python/Pillow and Chromium are verification-only, not dependencies of
the browser executable.
