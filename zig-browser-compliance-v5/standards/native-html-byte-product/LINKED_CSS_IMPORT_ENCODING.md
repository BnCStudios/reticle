# Inherit CSS byte encoding along the active @import branch

[CSS Cascade §2.2](https://www.w3.org/TR/css-cascade-3/#processing) defines an imported sheet's fallback encoding as the importing sheet's own encoding. [CSS Syntax §3.2](https://www.w3.org/TR/css-syntax-3/#input-byte-stream) places that fallback below the imported sheet's own charset evidence.

The already validated raw response keeps its original bytes. Its projected view now returns both the existing preamble offset and the effective fallback for direct imports. Only an accepted UTF-8 declaration or BOM can promote a legacy-environment sheet to UTF-8 in this lane. Each import receives the current walked branch's fallback. Unmarked ASCII does not make the parent UTF-8. Choosing UTF-8 inside one branch has no effect on siblings. An imported response can still supply its own stronger proof, or be refused when its declaration would require an unsupported decoder.

The release route remains the existing explicit recovered same-origin allowlist. No HTTP header observation has been added to the recovered import callback. The historical, cross-origin, integrity, budget, media, path, depth, and cycle controls are unchanged.

## Replay

Run `linked_css_import_encoding.py --native <styled-candidate> --chromium <pinned-chrome> --font <pinned-noto-sans> --out <candidate.json>` in the existing HTML byte-product directory. Use `--reference-only` to prove the expected previous wave382 failures against the actual wave382 binary. Both engines receive the exact same document bytes, bodies, and raw root SRI; requests, rendered background and geometry, and raw digests are recorded. The 90 cases cover 54 newly supported same-input documents, 6 pre-existing positive controls, and 30 deliberate refusals (including a route absent from the native allowlist, raw integrity, independent siblings, missing evidence, and unsupported legacy charset). Chrome can successfully render the route deliberately withheld from native; native must not request it.

There is no WPT or captured production site credit. None of the 23 preserved archived stylesheet bodies contains an @import directive. Keep the existing 39 and 52 linked encoding gates and previous native release regressions intact.
