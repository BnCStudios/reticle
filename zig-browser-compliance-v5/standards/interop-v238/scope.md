# Native gap decoration CSSOM declarations and computed shorthand

Synchronous row-rule, column-rule and bidirectional rule setters write
typed width/style/color lists. Repeats preserve count and per-repeat
item structure. A shorthand is only projected when corresponding
longhand lists and repeat shapes agree: mismatch yields empty CSSOM,
rather than pretending used-value cycling affects serialization.
Existing computed setters now accept prior overwritable width/style/
color history within this family, not unrelated writes. Prior computed
native behavior is unchanged over 360 gap checks and 336 border-color
checks. No painting, axis placement, or used-value cycling is claimed.

Pinned Chromium 158.0.8127.107 and pure Zig agree on all 64 assertions of
four unchanged original files: 39 gap computed shorthand, 6 multicol
computed column-rule, 16 genuine individual setter / computed and
specified shorthand reconstructions, and 3 computed-to-declared
roundtrips. Native ReleaseSafe declaration 361/361 and computed
107/107. Column-fill balance-all still disagrees with the pinned
browser and is not counted. The bidirectional independently styled
fixture is not counted; the current scoped probe does not replay its
full stylesheet cascade. Candidate CSS total 2,987/40,514 (7.37%).

## Synchronous parser writes and geometry-only Grid contributions

The isolated parser-writes profile borrows a live transaction view to convert
BigInt primitives to decimal DOMString in document.write and writeln. The
view and BigInt handles never escape the callback; output is preflighted
before staging bytes. Existing unsupported objects, symbols, binding
leakage, and argument and byte limits remain held. The verification script
compares six new ordinary authored Chromium trees, original fixture stability,
and four atomic holds. Tree corpus credit is unchanged.

Typed independent nested Grid content can contribute exact block size under
actual owned Subgrid width. The geometry-only contract does not admit
real-site children or confer paint authority. Scoped positivity verifies
row and following sibling movement at two widths; ownership, alias,
width-mismatch and cycle cases remain atomic refusals.

To reproduce declaration probes, copy the supplied probe beside
`zig-browser-style/src/cssom_declarations.zig` in scratch, compile it
with the project's pinned Zig, and run the exact original verification
scripts. No new native site first frames are counted.
