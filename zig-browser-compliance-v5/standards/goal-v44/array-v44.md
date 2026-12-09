# V44 Array callback and compareArray exact Test262 lanes

Two independent closed recognizers read unmodified blobs at the sealed
Test262 pin. They parse every token before enrollment and derive required
strictness modes from metadata. They do not rewrite fixtures or select only
some assertions. Unknown host operations, prototype/accessor edits, unproved
this aliases, unbounded length, and nested callback loops are refused. Authored
negative controls are separate and never count as upstream passes.

The callback lane covers native ordinary/arrow closures, capture, sparse
arrays, direct and borrowed callbacks, and guarded explicit typed thisArg.
Sloppy ambient this is not available as value flow. When fixtures assert
inside callbacks, the exact executed count from the isolated Chromium realm
is the candidate expectation, with nonzero/static lower bounds; both
results retain phase and failure state. The results on the v44 final-engine
binary are 361/391 exact files, 752/782 case-modes (Chromium 782/782). All
30 native gaps are non-strict primitive-this boxing; the same strict fixture
paths pass. Five separate safety refusals were exercised without executing
their source. The authored typed-this control records the same remaining gap,
and incorrect assertions are detected in both engines.

The compare lane admits only the literal compareArray.js include and proven
own arrays (no array-like getter or prototype semantics). The Chromium realm
installs byte-verified original upstream sta.js, assert.js, and compareArray.js.
The wrapper counts assertion boundaries without replacing the official check,
including nested failure handling. SameValue distinguishes signed zero and
treats NaN correctly; authored positive and deliberately wrong signed-zero
controls verify both paths. On v44 final-engine, 16/19 files match in all
required modes (32/38); Chromium passes all 38. Six native failure modes retain
labels for unsupported coercion and bounded VM storage limits.

The two lanes add 377 distinct exact IDs over the prior 1,511 and do not
overlap each other. This is not full Array API or ECMAScript conformance.
For exact replay, use each adapter's --help with the pinned repository,
fixed Chromium, final Test262 harness, and prior v41/v42/v43 report seals.
