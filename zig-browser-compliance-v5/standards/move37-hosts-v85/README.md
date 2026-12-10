# Move 37: independently witnessed container hosts

The existing opt-in scripts-off first-frame route registers at most eight measured inline-size hosts in real source DOM preorder. It binds every witness to the exact DOM source identity, containing box, generation and final layout slot. Guard evaluation follows the subject's actual parents, excluding the subject and its siblings. A nearer eligible host that does not match never falls back to a farther one. Each early measurement must still match the independently completed layout before publishing any frame or action map.

This admits independent direct body siblings and directly nested integer-width hosts under an already measured integer-width host. Conditional rules on an inner host itself are evaluated against its ancestors before its own width is measured for descendants. Each host can use explicit integral padding and borders; size predicates read content width, not paint or border width. Empty, explicitly styled type=button controls are tested only for paint/action geometry, not form behavior. The existing receipt's owner and inline width fields still summarize the first host; action rows and all query results depend on every applicable host witness.

The actual Zig CLI and pinned Chromium matched all 14 new owned full RGB frames: 11 documents include real native action geometry, and three use only painted blocks to isolate the earlier singleton-host refusal. Cases cover both sibling orders, two- and three-level nesting, unrelated ordinary ancestors, nearest false without fallback, measured outer guards changing the inner width, logical combinations, border/content differences, and fractional sibling thresholds with the same rounded width. Baseline and the candidate opt-out still refuse all new fixtures; nine new scope controls emit no partial frame. The native ReleaseSafe suite includes a unit confirming every host and deliberately faulting the second witness while leaving the first intact.

Existing checks preserve 41 prior authored frames, and an unchanged older multiple-host refusal now renders pixel-for-pixel as well. The 2,067 pinned input opt-out check saw no exit or output changes. This is not historical per-WPT scoring, and none of the new cases earns official WPT credit.

Named or block-axis hosts, arbitrary fractional/relative nested host widths, scrollbar-dependent size, size units, live DOM updates, and real sites are not certified.

## Reproduce

Requires pinned Chromium Headless Shell 158.0.8127.107, Python with Pillow and Playwright, and Inkscape.

    python3 verify.py --baseline /path/to/v84-renderer --candidate /path/to/new-renderer --chromium /path/to/chromium --out /tmp/hosts.json

The v79 retention runner moves the two now-supported older cases to the positive side. The v84 retention runner compares prior nested guard snapshots byte for byte. The older v83 retention runner is in move37-nested-v84. Candidate digests in reports identify the exact binary used; equivalent debug builds may differ because paths are embedded.
