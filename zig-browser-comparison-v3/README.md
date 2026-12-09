# Browser comparison v3: button projection correctness

This checks both engines against a fixed independent answer for eight small pages.
It compares ordered button labels and enabled state, not accessibility tree names,
CSS visibility, actual clicking, rendering, browser compatibility, or speed.
Duplicate visible labels stay separate. On the Zig side, enabled buttons must
have a positive action ID; on the Chromium side, an independent observer
collects `textContent`, the HTML `hidden` marker, and `:disabled` from the DOM.

From this directory, use Python 3 and the Zig 0.17.1 toolchain:

```sh
(cd ../zig-browser-live-form && zig build cli -Doptimize=ReleaseSafe)
python3 -B -m unittest -v
python3 -B compare.py --zig ../zig-browser-live-form/zig-out/bin/zig-live-form
# add --chromium /path/to/chromium if detection is insufficient
```

The CLI emits JSON; exit 0 means all paired cases matched the declared outcome,
and exit 2 means one or more are missing, mismatched, or failed. A missing or
unlaunchable browser is not a mismatch or a speed win. Fixture files and
adapter source are local, and Chromium receives only a self-contained data URL
and a temporary profile. Do not change fixtures to arbitrary web content.

## Measurement boundaries

* A fresh child process per case and fresh Chromium profile make this suitable
  for correctness checks that avoid session carryover. This is not a cold
  latency result: OS caches, start boundaries, adapter setup, output, and work
  are not matched.
* Warm latency is not reported: the Zig snapshot CLI is stateless and
  Chromium's `--dump-dom` exits. Warm throughput needs equivalent persistent
  session adapters and verified correct outcomes.
* Even a complete correct pair cannot enable a performance ratio here.
  A later measurement should use the same operations and boundary in each
  persistent adapter, record engine revisions and ordered trials, and keep
  cold/warm samples separate. Feed those, not this semantics probe, to the existing
  scorecard. Both people and agents need their own evidence.
