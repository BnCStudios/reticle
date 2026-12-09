# CSSOM checkpoint 58

The integrated pure-Zig declaration probes verified 17 new distinct pinned
original WPT fixtures: nine specified and eight computed. Every fixture
completed all original assertions on Zig and the pinned sandboxed Chromium.
The unchanged WPT inventory and denominator (40,514) remain in force.

- Shape CSSOM now computes clip/motion shape coordinates and rounded radii
  from symbolic percentages and real font dimensions. Rect and xywh values
  canonicalize to inset without inventing a layout box.
- Tree-count functions remain symbolic until a known target sibling index
  or count is available. The exact mobile text-size adjustment test uses a
  source-proven first-child index, not a probe default.
- Animation and transition shorthands canonicalize typed declaration lists.
- Subgrid declarations preserve named and empty line slots and bounded
  repeat syntax. Used subgrid layout remains unsupported.

Full predecessor native retention confirms 538 specified + 163 computed
+ 27 CSS Color variants = 728/728 with zero losses. The separate specified
discovery adapter recognizes an additional already-credited CSS Color URL;
its overlap is not another counted case. Computed shape CSSOM does not
establish paint or hit testing, and timeline shorthands do not establish
animation playback.

Fresh witness reports: `cssom-specified.json.gz`, `cssom-computed.json.gz`.
Exact prior retention: `cssom-retention.json.gz`. The proof uses stock pinned
source bytes, all original assertions and closed loopback requests. See
the neighboring replay scripts and pass v57's sealed CSS ledger to both.
