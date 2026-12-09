# Native JavaScript vs an independent Node reference

Run after building the Zig JS target:

    python3 -B js_semantics.py --zig ../zig-browser-js-core-v4/zig-out/bin/zig-js-core --output js-report.json

This runs 100 source-controlled programs in ten semantic groups. They cover
arithmetic and precedence, numerical boundaries, signed zero, NaN/infinities,
strict comparisons, escaped/Unicode strings, short circuiting, lazy ternaries,
lexical scope, branch state, and token/comment boundaries. Each case invokes
the native Zig CLI and compares its tagged value with a fresh local Node VM
context. The result contains the exact source, independent expected value and
native observed value. An unavailable executable is not a pass; a mismatch,
nonzero exit, malformed result or per-case timeout is a failure. Signed zero
is represented separately from positive zero on both sides. The suite accepts
no external or caller-provided JavaScript.

The initial checkpoint-04 comparison against Node v24.22.3 reported 98/100:
JS-S012 rejected a leading-dot decimal and JS-S050 rejected an escaped line
break. The checkpoint-05 VM accepts the leading-dot form and drops escaped LF,
CRLF, or CR from a string; regular newlines inside a string still reject.
Re-running the same corpus passed 100/100. Node is a development reference only;
it is not linked, shipped, or required in the browser runtime.

This authored subset corpus is not official Test262, an ECMAScript compliance
percentage, or a claim about unsupported language features, browsers, the DOM,
or untrusted script isolation.
