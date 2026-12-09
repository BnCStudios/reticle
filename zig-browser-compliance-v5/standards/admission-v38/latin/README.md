# Trusted local Latin UTF-8 adapter

Run with Zig 0.17.1 and the two locally supplied SHA-pinned Noto Sans TTFs:

```sh
python replay.py --zig /path/to/zig --font-dir /path/to/fonts \
  --source-root /path/to/component/root --json result.json
```

The native test resolves the real registered face, verifies cluster boundaries,
face/glyph identity, hmtx advances, cumulatively rounded layout coordinates
and outline presence. The legacy page provider remains ASCII-only; this is a
reusable native adapter, not a browser UTF-8 rendering or text-shaping claim.
No font bytes ship in this folder.
