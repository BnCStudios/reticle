# Paired Chrome comparison

Runs the same authored pages through the pinned Chrome for Testing headless shell and our engine, on one machine and over one protocol, and writes one JSON report.

```sh
zig build paired -Dchrome=/path/to/chrome-headless-shell -Dout=/path/to/report.json
```

- Static pages (`src/pages`) are compared by document, computed style, boxes and pixels.
- Interaction pages (`src/interactions.zig`) receive the same `Input.dispatchMouseEvent`, `Input.dispatchKeyEvent` and `Input.insertText` messages, each sent after the last was acknowledged. Compared afterwards: the event log the page kept, focus, form values, address, document and pixels. Each page is also opened without any input; a row that is equal but the same without input counts as `input_independent`, not as `equal`. A difference stays a difference. The `input-unpainted-` pages have controls without a background. Text is transparent, so glyphs are not compared, except on the two `input-password-` pages. Hover events and event coordinates are not logged.
- `human_agent` in the report compares our engine with itself: the same task by CDP input and by its agent actions. Chrome takes no part. Pointer moves are left out, and `left_out` names the pages that have no agent run.

Only the `chrome-headless-shell` with the SHA-256 in `src/chrome.zig` is started as Chrome. It is hashed through the open file that is then started, and anything else is refused without being run.

The report has `"format": "zig-browser-paired/2"`. `slices` holds only comparisons of Chrome with our engine, and `correctness_sha256` covers only those. `human_agent` has a hash of its own; if it could not be made it has a `failure` and no hash, and the command exits with 1, but `slices` stay valid. A difference is a result and does not fail the run. Timings are diagnostic.
