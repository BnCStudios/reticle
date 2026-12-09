# Trusted static font-weight provider replay

Requires Python 3, Zig 0.17.1 and the two locally supplied Noto Sans TTFs matching
the SHA-256 pins in the report. No fonts ship with this test.

```sh
python replay.py --zig /path/to/zig --font-dir /path/to/fonts \
  --source-root /path/to/component-root --json result.json
```

The Zig test calls the actual page font-metrics provider, measures the glyph at
20 px and checks that the face bound for painting has a decodable outline.
It does not attempt CSS font synthesis, hinting, or compare complete pages.
