# Loopback-to-frame proof

Build the pinned Sluice loopback client and Live Form CLI, then run:

```sh
python3 -B test_fetch_frame.py \
  --client ../zig-browser-loopback/zig-out/bin/sluice-loopback \
  --engine ../zig-browser-live-form/zig-out/bin/zig-live-form
```

An ephemeral owned server at 127.0.0.1 supplies the actual document. The test
proves network bytes become one engine-derived action observation and a rejected
HTTP status emits no markup. It exercises two executables, not an integrated
browser session, redirect follower, visual browser event, or public site.
