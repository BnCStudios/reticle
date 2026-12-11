# v218: owner-bound mask type and passive dual-icon painting

Two scoped Zig implementation changes on top of v217. No dependency, site
input, default browser budget, stylesheet budget or DOM attribute cap
changed. No new pinned-suite credit.

* Standalone certified integral grayscale SVG masks resolve literal inline
  alpha/luminance, declaration order and importance, overriding presentation
  values. The authenticated source node and immutable raw inline value must
  be consumed by the actual painter. Competing stylesheets or an incomplete
  topology remain unadmitted. Pinned Chromium: 7 exact complete RGB frames
  and 11 deliberate zero-output native refusals.
* A certified passive code-header owner paints the visible one of two
  individually validated, co-located SVG icons using computed color and
  opacity. It does not emit a click action or ignore visible metadata. Three
  authored controls match exact RGB in the icon crop and 12 mutated
  controls refuse; the untouched 339-byte path is an additional literal
  refusal at the existing attribute limit, not a render of the archive.

Full gate: 347 cascade, 379 intake and 127 layout Zig tests passed;
2,067 retained results unchanged (1,852 produced, 215 guarded refusals).
The same archived Bootstrap Dashboard is the only nonblank native
first frame of ten (scripts off); full pinned CSS 2,957/40,514, JavaScript
9,296/53,832, HTML tree 1,956/1,973. The new standalone mask does not
support the original Vercel page's embedded geometry; the original
Tailwind page still needs grid, inline layout and path intake.

For the inline mask, unpack inline-mask-fixtures.tar.gz in an isolated
directory and run verify-inline-mask.py from there, passing the absolute
path to the existing standards/site-gate-v82/dashboard-pair.py helper,
pinned Chromium Headless Shell 158.0.8127.107, and the native renderer.
The kit uses Chromium only as the reference, not to produce native SVG.
