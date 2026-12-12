# String well-known Symbol protocol dispatch

The split, replace, replaceAll, match, matchAll and search operations now
dispatch to real well-known Symbol hooks on ordinary objects. Hook lookup
preserves original receivers, arguments, getters and abrupt completions;
primitive search values do not trigger prototype hook lookup, as required
by current ECMAScript and observed in pinned Chromium. replaceAll and
matchAll validate an object marked as a RegExp via its live flags before
looking up the requested hook. includes, startsWith and endsWith perform
that classification after receiver string conversion.

String.prototype is an actual branded object when observed. Native String
own indices and length remain exotic UTF-16 positions. Genuine ordinary
String prototype edits, boxed-string access and direct method calls share
normal property lookup. Existing literal fallback is still native UTF-16,
with the same arguments and result behavior. String's branded prototype
keeps its ordinary parent lazy: observing it does not materialize unrelated
default prototypes. The first attempted eager form was rejected; all 28
affected prior modes were rerun unchanged in Chrome and restored natively.

Plain match, matchAll and search require a real RegExp fallback when no
protocol hook is supplied. That fallback remains explicitly unsupported,
rather than being implemented as a misleading literal split/search. No
RegExp parser, Unicode RegExp, Intl, or generalized BigInt proto claim.

The pinned comparison verified 22 implementation-dependent originals
(44 modes) plus 61 independently checked already-passing originals
(122 modes). All 191 exact uncredited originals in the scoped cohort ran
in their required modes; no changes to assertion bodies or helper.
Eleven authored cases with 62 assertions and three specific native refusals
are not Test262 credit. The previous 11,638-ID roster is retained only
after a byte-identical rerun of every required native diagnostic mode.
The pinned denominator is 53,832, not the 191-case cohort.
