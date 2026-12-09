# Measuring fixes on the same upstream suites

Checkpoint 12's reports are immutable. To compare a new ReleaseSafe build
to those reports, use the same paths and pinned reference documented in
[UPSTREAM_V12.md](UPSTREAM_V12.md) and add:

    -Dupstream-baseline=/absolute/path/to/zig-browser-compliance-v5/standards

The comparison records each recovered case, any prior pass lost, and the
exact enrolled source and Chromium reference. It fails on dropped or
changed fixtures, altered browser evidence, comparable cases that become
unrun, and regressions. A net gain does not hide a regression. This is a
regression gate, not a claim that test coverage or compatibility is
complete; the broad strict compliance gate remains separate.

For an existing run, without rebuilding:

    python3 -B upstream_delta.py --baseline ../zig-browser-compliance-v5/standards \
      --current zig-out/upstream/css-0-of-32 --output delta.json

The same wide HTML and JavaScript reports are replayed unchanged.
CSS shard 0/32 is the comparison against the prior baseline. Other CSS
shards are coverage runs and must not be mixed into its before-and-after
number. CSS parity here means each engine met the upstream reference-test
relationship; not a cross-engine screenshot identity.

## Separate CSS coverage

A second disjoint CSS shard (index 2 of 32) was run against the unchanged
checkpoint-12 Zig executable (SHA-256
`28f0be276c8d5c86b747f41ecc993711c6bf8187474cbf0e022961ce46ff728e`).
Of 149 pairs, Chromium met 112 expected relationships in this adapter,
33 differed and four were inconclusive. Zig and Chromium both met one
expected relationship, Zig disagreed on one and rejected at least one
side of 147. See `css-shard2-v12-baseline.json`; this deliberately does
not contribute any checkpoint-13 gain.

## Results on the original scope

| Lane | Before | After | Remaining gaps in enrolled execution |
| --- | ---: | ---: | --- |
| Wide HTML vs Chromium | 905/1,109 | 1,050/1,109 | 59 differences; 864 upstream records outside this adapter |
| Wide CSS shard 0/32 | 0/157 paired passes | 1/157 paired passes | 154 unsupported and two native mismatches |
| CSS geometry | 20/24 | 21/24 | Three geometry differences |
| Wide Test262 | 85/399 | 265/399 | 134 engine gaps; zero mismatches; 53,433 standalone files outside adapter |

HTML implements standards-based frameset/tree insertion, ruby implied
end tags, select and formatting recovery, and SVG/MathML tree integration
rules in the [WHATWG parsing spec](https://html.spec.whatwg.org/multipage/parsing.html).
These are changes to the browser-shaped HTML parser, also used by the
opt-in stable-ID mode. The legacy default parser is not migrated.
CSS adds bounded [conditional declarations](https://www.w3.org/TR/css-conditional-3/#at-supports),
color-only background shorthand and signed horizontal margins. The actual
upstream CSS pair recovered is `css/css-conditional/at-supports-018.html`;
both engines independently satisfy its reference relation. Two newly
renderable custom-property tests are recorded as differences, not passes.
JavaScript adds bounded primitive conversions, parsing, and selected built-in
[ECMAScript numeric semantics](https://tc39.es/ecma262/multipage/numbers-and-dates.html).
Each of the 85 established Test262 matches remained a match.

All values are scoped to pinned workloads. Full official WPT execution
is still blocked on the host; this checkpoint neither adds a runtime
dependency nor silently changes the full-corpus denominator.
