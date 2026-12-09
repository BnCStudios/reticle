# Checkpoint 25: linked CSS and reduced motion

This archive combines the linked-resource work with the follow-up reducing
the gap between the CSS spec and the frozen Bootstrap Dashboard. The
steps below are independently tested; downloading a sheet is not counted
as rendering a page.

## Linked CSS

The bounded local renderer follows directory-relative and root-relative
links at their correct logical document paths. The explicit existing
literal loopback boundary stays in place. Public origin fetching,
redirects, credentials, traversal, query strings, and cross-origin
stylesheet policies are not introduced.

SHA-256, SHA-384, and SHA-512 subresource integrity is verified over the
delivered bytes, before any CSS decoding or removal of the leading
UTF-8 encoding declaration. If multiple algorithms are present, only
the strongest supported family can authorize the response. The profile
refuses empty or unsupported-only supplied metadata rather than silently
making an unsigned request. See [W3C Subresource Integrity](https://www.w3.org/TR/sri/#does-response-match-metadatalist).

The linked profile admits up to **256 KiB aggregate** and passes its bounded
source to the compiler without the old 16 KiB compiler-input barrier.
Transport uses a lazy off-stack scratch buffer; compiler scratch is also
off-stack. Unlinked snapshots retain the original 16 KiB ceiling.
Independent selector, rule, declaration, and render budgets remain. Valid
active CSS exceeding 16 KiB is proven to paint in the linked profile;
the same inline-only input is explicitly refused. At the aggregate cap
the complete frame publishes; one extra byte does not. A failed
integrity check does not mutate the previous caller-owned frame.

## Reduced motion

The static renderer evaluates
[`prefers-reduced-motion`](https://www.w3.org/TR/mediaqueries-5/#prefers-reduced-motion)
in both CSS rules and stylesheet media attributes. An explicit desktop
`--reduced-motion reduce|no-preference` selects the profile; default is
`no-preference`. The boolean form matches only `reduce`. The new flag
does not apply to scripted/stable modes. This is a CSS media feature,
not an animation engine or reduced-motion CSSOM implementation.

The Chromium comparison covers **22 actual paint decisions**, including
the three known clause types projected from pinned WPT, and **14 invalid
controls**. The WPT source is verified by Git blob; no upstream test scripts
are executed. Linked media does not fetch inactive styles in this
bounded native profile. Chromium may fetch but not apply the inactive sheet.

## Exact Bootstrap Dashboard

We replayed the separately frozen public HTML and its two original
linked stylesheet responses at 1280×800, scripts off and no live fallback.
The two responses total **232,999 CSS bytes**. Zig requests both at their
exact original paths on loopback and verifies the primary response using
the digest authored in the unmodified HTML. Chromium preserves the
original site origin. Raw third-party bodies and Chromium screenshots
are deliberately excluded from this source archive.

The loader-only build moved the checkpoint-23 rejection from
`UnsupportedStylesheetPolicy` to `UnsupportedMedia`. Reduced-motion support
then exposed the old compiler's `SourceLimit`. The attached final
observation reports the next barrier after lifting that linked-only
source limit: UnsupportedAtRule. The first exact Bootstrap @keyframes
rule (progress-bar-stripes) independently reproduces that rejection,
while Chromium recognizes it. There is no native screenshot.

## Reproduce existing gates

From the test profile directory:
    
    zig build test-stylesheet-integrity \
      -Dchromium=/path/to/pinned/chrome-headless-shell \
      -Dstyled-candidate=/path/to/zig-styled-browser

There are 12 Chromium integrity-application checks, plus 10 explicitly
labeled policy observations. Independent HTML and scoped Test262 counts
held from the checkpoint-24 run. A fresh Chromium CSS shard report had
two changed reference outcomes despite identical native outcomes; the
attached final CSS replay uses the exact archived Chromium references,
so reference variation is not mistaken for a native regression. That
157-case shard replay does not imply overall CSS parity.
