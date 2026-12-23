# Paired Chrome comparison

Runs the same authored pages through the pinned Chrome for Testing headless shell and the v2 engine, on one machine and over one protocol, and writes one JSON report.

```sh
zig build paired -Dchrome=/path/to/chrome-headless-shell -Dout=/path/to/report.json
```

- Static pages (`src/pages`) are compared by document, computed style, boxes and pixels.
- Interaction pages (`src/interactions.zig`) receive the same `Input.dispatchMouseEvent`, `Input.dispatchKeyEvent` and `Input.insertText` messages, each sent after the last was acknowledged. Compared afterwards: the event log the page kept, focus, form values, address, document and pixels. Each page is also opened without any input; a row that is equal but the same without input counts as `input_independent`, not as `equal`. A difference stays a difference. The `input-unpainted-` pages have controls without a background. Text is transparent, so glyphs are not compared, except on the two `input-password-` pages. Hover events and event coordinates are not logged.
- `human_agent` in the report compares the v2 engine with itself: the same task by CDP input and by its agent actions. Chrome takes no part. Pointer moves are left out, and `left_out` names the pages that have no agent run.
- `-Dstyled=/path/to/zig-styled-browser` adds `chrome_styled`: static pages in the styled runtime (v4 line). Its command line shows only the parsed document, so style, boxes and pixels are `unsupported`. A page it refuses for a known missing capability is `unsupported` too; any other failure is an `error`.

Only the `chrome-headless-shell` with the SHA-256 in `src/chrome.zig` is started as Chrome. It is hashed through the open file that is then started, and anything else is refused without being run.

`slices` holds only comparisons of Chrome with the v2 engine, and `correctness_sha256` covers only those. The other two members have a hash of their own. A comparison that could not be made has a `failure` and no hash, and the command exits with 1; the finished ones stay valid. A difference is a result and does not fail the run. Timings are diagnostic.
