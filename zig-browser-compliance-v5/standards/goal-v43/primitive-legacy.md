# Legacy primitive Test262 checks

Fixed upstream revision: `169bb1606b2fa39589677883e833eb5ebf210cd9`. The census checks the tracked Git blobs and consumes all tokens of an eligible fixture. `_FIXTURE` support paths, includes, module/async/raw scripts, and negative cases are not scored. `generated` is informational under this pin. The bounded primitive scope rejects unknown identifiers/calls, async behavior, external dependencies, and unchecked syntax. In the expanded lane a declared helper function is callable only through a statically bounded acyclic name graph, and every helper that contains an enrolled failure guard must be reachable in that graph.

Older Sputnik fixtures express assertions as `if (condition) { throw new Test262Error(message); }`. Their **original source** runs after the exact pinned `harness/sta.js` setup in separate Chromium realms; the standalone Zig harness opts into its native equivalent. An expected passing fixture has no uncaught errors; any failure arm entered either throws the actual error or fails the engine run independently. Separate positive and deliberate failing controls in both strict and sloppy mode validate the dormant and entered paths. The failure guards are never miscounted as invoked `assert` callbacks.

Standalone replay from the original workspace, with an immutable pinned Chromium file and independently built harness:

```sh
D=zig-browser-compliance-v5/standards/goal-v43
python -B "$D/primitive-legacy.py" --repo wide-test262-source \
  --inventory-only --direct-helpers --callable-guards \
  --output "$D/primitive-legacy-callable-inventory.json"
python -B "$D/primitive-legacy.py" --repo wide-test262-source \
  --harness /path/to/zig-test262-subset --chromium /path/to/chrome-headless-shell \
  --direct-helpers --callable-guards \
  --sealed-inventory "$D/primitive-legacy-callable-inventory.json" \
  --prior-ids "$D/primitive-prior-ids.json" \
  --output "$D/primitive-legacy-definitive.json"
```
