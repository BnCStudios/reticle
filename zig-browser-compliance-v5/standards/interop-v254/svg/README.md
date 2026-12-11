# Paint effect stack ownership

The native SVG writer now checks that a close matches the actual opening owner, effect kind and frame slot. Ordinary isolated-opacity borrowers, rounded SVG-and-label groups and glyph clips stay in their existing visual lanes. No filter, grayscale, mask or clipping capability is inferred from the existence of a group.

Three focused scope tests and the real writer test pass. One unchanged authored scene with two opacity groups emits the exact same SVG through the baseline and the integrated native CLI; its complete 12,000-pixel image also matches independent pinned Chromium. The real writer refuses a private test stream with mismatched restore ownership. This is an ownership invariant and not a Vercel render claim.
