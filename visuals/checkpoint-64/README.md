# Iterative replay of the same ten public pages

Zig emitted **0 of 10 frames** on the unchanged archived snapshots. This
checkpoint takes several measurable steps through the loading failures, not a
site or screenshot-parity milestone. No input was edited and no refusal was
substituted with a Chromium screenshot.

The same top-level HTML hashes and same 1280×800 fixed first-frame loopback
profile were used in baseline, round 1, and round 2. The held Bootstrap profile
also served its two unchanged stylesheets. The document check remains
fail-closed for unsupported active, shadow-root, or visible content. Separate
Mozilla, Tailwind and Three.js profiles use HTTPS stylesheet bytes explicitly
provided to the local replay, not a live site fetch by Zig.

| Site | Verified progress or remaining first blocker |
| --- | --- |
| Mozilla | Opt-in origin mapping fetched four real stylesheets originally rejected by reference syntax. An explicit path allowlist let the second round fetch all five active assets. Next: an active `@font-face` rule. |
| React | Document admission now succeeds for its empty head `noscript`; next is a stylesheet not present in the archive. |
| MDN | Declarative shadow templates remain refused. |
| GitHub | Supported inert ordinary templates now pass; next is unsupported anonymous cross-origin stylesheet policy. |
| Tailwind CSS | Separately fetched same-URL CSS enrichment: both files now reach the compiler. Next: layered CSS or feature-query handling, depending on profile. |
| Bootstrap Dashboard | Two held sheets served unchanged. Fixed first frame gets from rule 44 vertical alignment to rule 45 table caption/collapse; still no frame. |
| Three.js demo | Separately fetched same-URL CSS enrichment: fixed first frame advances from the scroll-boundary property to cursor/text-transform in rule 4. Scripts remain off; no WebGL claim. |
| OpenStreetMap | Still refuses a visible scripts-off fallback with an unsupported external resource. |
| web.dev | Inert ordinary templates now pass; scheme-relative stylesheet reference remains refused in the default route. |
| Vercel | Inert ordinary template now passes document admission; next is a stylesheet not present in the archive. |

Older capture files do not include cryptographic body hashes for Tailwind's
two CSS chunks or Three.js's main CSS. They are **fresh, separately labeled**
same-URL enrichments with hashes in the evidence, not reconstructed archival
assets. Default reference handling and four-sheet legacy limit are unchanged.
Certified CSS has a bounded 1 MiB raw aggregate (not a larger compiled
cascade). The explicit capture path list permits up to eight pinned fixture
routes without opening outbound URLs. Without a fixed input position, the
runtime does not claim overscroll behavior support.

[Archived baseline](v63-archive-baseline.json) ·
[Round 1 archived](round1-archive.json) · [Round 2 archived](round2-archive.json) ·
[Mozilla exact stages](mozilla-held-and-enriched.json) ·
[Bootstrap held / Tailwind and Three enriched](bootstrap-tailwind-three-final.json).
