# Original fixture conformance corpus

This bounded test corpus uses original, artificial documents and actual Zig
ReleaseSafe entry points. It is not WPT, an external-site run, a Chromium
comparison, or a claim of standards conformance.

Build with Zig 0.17.1 from this directory beside the original packages:

```sh
here="$PWD"
(cd ../zig-browser-live-form && zig build cli -Doptimize=ReleaseSafe --prefix "$here/build/live")
(cd ../zig-browser-painted-frame && zig build -Doptimize=ReleaseSafe --prefix "$here/build/paint")
(cd ../zig-browser-runtime-v3 && zig build -Doptimize=ReleaseSafe --prefix "$here/build/runtime")
python3 -B corpus.py --snapshot build/live/bin/zig-live-form --paint build/paint/bin/painted-frame \
  --runtime build/runtime/bin/zig-browser-runtime
```

Omit `--runtime` for no socket calls. With it, the harness creates ephemeral
owned IPv4 loopback fixtures and checks the actual request path. The upstream
packages use pinned Zig packages; use their already verified caches where
available. Python 3 standard library only.

A passing case verifies a stated project contract, not necessarily a browser
compatibility claim. A known-gap case verifies today's documented divergence;
changed gap behavior causes a nonzero result and must be reviewed, not silently
skipped. The shell command also returns nonzero for ordinary behavior changes.
The direct SVG comparison uses actual independent XML parsing, validates the
viewport and requires every returned action rectangle to appear in the Burin SVG.
These subprocess checks exercise fresh snapshots, not post-action revisions,
same-session recovery, pointer or keyboard input, accessible-platform output,
JavaScript, visual/raster parity, or comparative performance.

## Last run, Dec 8, 2026 UTC

* 10 local contracts passed: seven document cases, the exact 64 KiB snapshot
  ceiling, and two atomic runtime rejections (redirect and invalid document).
* Five representative fixtures passed through real TCP with matching action
  names, IDs and rectangles plus SVG agreement. They are an additional
  integration check of five of the existing document cases, not five new
  compatibility cases.
* Six divergences pinned: mismatched tags, optional list-item closing tags,
  first-legend exception, link activation, aria-label naming and &copy; decoding.
* No Chromium invocation, installed user-browser verification, or full-site
  browsing was performed.
