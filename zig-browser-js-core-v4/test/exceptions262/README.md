# Explicit JavaScript exception slice

The Zig VM runs explicit primitive throws, `try` blocks, named or optional
catch bindings, and `finally` with or without a catch. Syntax preflight stores
bounded cursors for each try’s body, handler, finalizer and continuation. An
active throw therefore stops the current expression and unwinds active scopes
without reparsing or re-running statements with side effects. A normal
finalizer preserves the pending return/throw/break/continue; an abrupt
finalizer replaces it. An uncaught script throw fails the transaction.
Budget failures, VM limitations and host denials are not scripted exceptions
and cannot be intercepted. Implicit JavaScript error objects, constructors,
object throws, and destructured catch bindings are not claimed.

Of the pinned 215 `language/statements/{try,throw}` files, seven need extra
harness includes, 91 request other unimplemented features, and 81 contain
other out-of-profile forms such as `new` or `eval`. Of the remaining 36
bounded candidates, 16 remain unsupported (e.g. function expressions or
object literals). These 20 fixtures run in all requested modes: three
positive source files and 17 early syntax-error source files. Thirteen
separate authored controls exercise richer runtime semantics. The exact
fixture paths are disjoint from the 399 frozen files and the 34 direct-function
files. Count each test file once, never once per mode.

With an already-built ReleaseSafe `zig-test262-subset` and the pinned local
Chrome for Testing Headless Shell 158.0.8127.107:

```
python3 -B zig-browser-js-core-v4/test/exceptions262/run.py \
  --baseline wide-conformance-v40/default-js.json \
  --harness /path/to/zig-test262-subset \
  --chromium /path/to/chrome-headless-shell \
  --output /tmp/exceptions-report.json
```

Fixture files are verbatim from Test262
`169bb1606b2fa39589677883e833eb5ebf210cd9` and retain their license.
Strict mode prelude insertion follows Test262 flags. The runtime and Chromium
execute the same unmodified script body in each requested mode.
