# Exact TrueType composite oracle

Replay with Zig 0.17.1, Python 3 and fontTools 4.61.1:

```sh
python oracle.py --zig /path/to/zig --font-dir /path/to/fonts \
  --source-dir /path/to/zig-browser-style/src --json result.json
```

Use the two installed Noto Sans Regular/Bold TTFs matching the SHA-256 values
in the report; the runner rejects substitutions. For each glyph, fontTools
decomposes composite transforms through a pen; the Zig test compares every tag,
point and segment in order, including implied half-unit points. The oracle
expects explicit refusal when any command requires finer than half a design
unit. It checks geometry, not rasterization, shaping, hinting or variable axes.

Fonts and generated command data are copied only inside a disposable directory.
No font bytes or derived commands are shipped; the JSON retains the digest of
each independently generated expectation stream.
