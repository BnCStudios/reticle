# Move 37: independently witnessed block-size containers

The existing static first-frame profile now supports definite size-container block heights and height declarations in the six container-relative units `cqw`, `cqi`, `cqh`, `cqb`, `cqmin`, and `cqmax`. These are resolved from current source-ancestor measurements, not from a selector cache or the viewport. An inline-only host cannot provide a block-axis measurement. A width-and-height condition selects a single eligible host, while nested conditions and min/max unit axes select independently. A nearest eligible false condition does not search a farther ancestor.

Bounds and content/border-box insets use the ordinary layout model. The early witness must agree with the completed owner/box and model before publication. The stage still rejects a dependent or auto host block height, arbitrary inline cascade on the profile, named selectors, unproved layout/writing modes, fractions in the existing integral height path, and missing fallback metrics. This does not add arbitrary container query styling, overflow, CSSOM, post-load mutation, or generic viewport units.

The archived WPT pair is served unchanged in an offline Chromium context. The Zig side uses the actual `snapshot --certify-static --fixed-first-frame --standards-body-flow` entry point and opts into the container profile when the source uses containment. The other 19 cases in the previous closed script-free subset remain a non-scoring check unless both exact sides render, satisfy the WPT relation, and match Chromium per pixel. Authored inputs are shown separately and do not change the pinned CSS denominator.

```sh
python3 verify.py --baseline /path/to/v85 --candidate /path/to/candidate \
  --chromium /path/to/pinned/chromium --wpt /path/to/pinned/wpt \
  --prior ../container-reftests-v85/baseline.json --out result.json
python3 retain-v85.py --baseline /path/to/v85 --candidate /path/to/candidate \
  --chromium /path/to/pinned/chromium --out retained-v85.json
```

Earlier owned checks can be rerun with the v85 directory's `retain-v79.py` and `retain-v84.py`. No Chromium, Python, or SVG rasterizer dependency is added to the Zig engine.
