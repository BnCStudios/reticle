# Product Chrome trace

Run one production executable in `--local-journey` against the pinned
Chromium headless shell on the same deterministic IPv4 loopback page.
Chrome gets ordinary authored scripts, not injected handlers. The
linked CSS, initial document, click coordinates, and destinations are
held constant within each pair. The trace stops comparing at the first
different observation; it does not turn anything afterward green.

From `zig-browser-test-profile-v8`:

```sh
zig build trace-product-journey \
  -Dstyled-candidate=/absolute/path/to/zig-styled-browser \
  -Dchromium=/absolute/path/to/chrome-headless-shell \
  -Dfont-regular=/absolute/path/to/NotoSans-Regular.ttf
```

The diagnostic target writes `zig-out/upstream/product-journey.json`.
Passing it means the script-free control matched and the report was
produced, **not** that mixed script behavior matches Chrome. For a
retained strict report, invoke `product_journey.py` directly with the
same three paths, `--output product-journey.json --strict`. Exit 1 means
a compared observation differed (or a required input/runtime failed);
the report distinguishes observed differences from later untested stages.

`product-journey-e5e9da5.json` records the mixed-script first divergences
on the product executable from release `e5e9da5ae6b249d9ace25f31ee0c3ad562ca69d0`.
The no-script case matches the observed link box, foreground, label,
click destination, and Back/Forward paths. Inline startup text is stale,
the external script is not fetched, and a click listener's URL change
does not affect the native click destination. This is not a JS parser
diagnosis or a Chrome compatibility pass. Back/Forward observations are
paths only, not network-resource or BFCache equivalence; no raster or
real-site credit is granted.

`owned-story-e5e9da5.json` is the separate existing owned-script story.
It reproduces six activations, seven presentation/action snapshots and
two atomically rejected actions against Chromium. It does not pass
ordinary author scripts into the local session or combine its history
path with that story. Preserve both tests as the product journey grows.

## History frame continuity (schema 2)

The script-free destination has its own linked stylesheet, action name,
relative URL, dimensions, and foreground color. The click, Back, and
Forward stages compare the published action and visual foreground as
well as the path. This catches returning the correct URL while retaining
the wrong page's frame. These are still observation checks, not pixel or
cache equivalence; the report lists actual HTTP requests separately.

`product-journey-history-9a93b5f.json` was generated from the unchanged
shipping binary at `9a93b5f40407d25b2ceb2d356004cdd31cec5481`.
The static control restores both distinct styled action frames against
Chrome. The three script cases still stop at their actual first
difference. The older schema-1 receipt above is unchanged.
