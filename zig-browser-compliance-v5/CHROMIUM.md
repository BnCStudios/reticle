# Target: near-1:1 Chromium behavior across HTML, CSS and JavaScript

Chromium is the acceptance reference. Node, XPath, native assertions and
upstream enrollment help diagnose behavior, but none can pass a Chromium gate.
The 500-case checkpoint is a development regression baseline, not all web
standards and not a Chromium comparison.

## Initial executable parity slice

Use Zig 0.17.1 and the same package pins from checkpoint 05. Build the native
JavaScript, CSS intake, and HTML tree executables as ReleaseSafe. Then from
this directory run:

    python3 -B -m unittest test_chromium_gate
    python3 -B chromium_gate.py --chromium /path/to/chromium --expected-version X.X.X.X --output chromium-status.json

The normal browser sandbox stays enabled. The harness loads only the fixed,
authored local fixtures in temporary profiles. It compares HTML element names, text, and parent order (not attributes or namespaces),
CSS computed display, and native JavaScript primitive/scoping outcomes as
separate lanes. Exit 2 means the reference or native execution was unavailable;
it cannot be counted as a pass. Exit 0 means only that all enrolled cases
matched, not that Chromium or web-platform parity has been reached.

The previous runner's --require-browser option covered only its CSS lane.
Use chromium_gate.py for cross-language Chromium acceptance instead.
[Official Chrome Headless documentation](https://developer.chrome.com/docs/automation-and-testing/headless)
explains why the DOM after page scripts execute can be captured by --dump-dom.

## Evidence to grow independently

| Lane | Initial observable | Required next coverage |
|---|---|---|
| HTML | Parsed DOM tree | Spec tokenizer states, namespaces, raw text, entities, implied and malformed tree construction, forms and iframe loading |
| CSS | Computed display | Cascade, inheritance, media, full computed values, coordinates, clipping, transforms, layout algorithms and reftest pixels |
| JavaScript | Primitive/scoping behavior | Realm semantics, builtins, modules, promises and scheduling, then DOM/event/API behavior through real page actions |
| Integrated behavior | Not certified by these primitive lanes | Run both pinned engines on the same pages/viewport; compare DOM, painted result and event outcomes before measuring performance |

Keep scoped known gaps, version and launcher provenance, paired observations,
and separate Chromium render/API evidence in the ledger. Do not infer any
of the larger columns from a pass in the initial slice. WPT and Test262
provide independently maintained tests; an unexecuted pinned fixture has no
compatibility result.
