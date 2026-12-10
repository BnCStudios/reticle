# Checkpoint 81: expand verified standards coverage and advance Dashboard

Standard test coverage uses exact original test bytes, with Chromium
and upstream agreement in the measured policy for each new test.

- [CSS](zig-browser-compliance-v5/standards/goal-css81/CSS_STATIC_V81.md):
  **2,490/40,514 (6.15%)**, 23 newly measured original matches.
- [JavaScript](zig-browser-compliance-v5/standards/goal-js81/README.md):
  **7,126/53,832 (13.24%)**, 13 new Test262 originals.
- [HTML tree](zig-browser-compliance-v5/standards/goal-html81/README.md):
  **1,941/1,973 (98.38%)**, eight new inert script-flag cases.

[Exact Dashboard replay](zig-browser-compliance-v5/standards/dashboard-hosts-v81/README.md)
moves rule 70 to 258, now blocked by a live responsive fractional width.
No fresh site frame. [The ten-site gate](zig-browser-compliance-v5/standards/site-gate-v81/README.md)
retains its exact inputs and distinguishes missing linked assets from
rendering failures.

[Container rebind lab](zig-browser-compliance-v5/standards/move37-topology-v81/README.md):
four unchanged-viewport authored frames and click targets match Chromium
through three non-size topology edits. The worklist does not replace a
committed frame on a failed transaction. Detached proof, not production
stylesheet, navigation or async behavior.
