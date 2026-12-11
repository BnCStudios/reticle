# Opaque Lab underline material

Run the ordinary authored snapshot regression with the current and previous
production executables and the pinned Noto Sans faces (regular, bold):

```sh
python -B verify.py /path/to/previous/zig-styled-browser /path/to/current/zig-styled-browser /path/to/NotoSans-Regular.ttf /path/to/NotoSans-Bold.ttf
```

The standalone and inline-anchor fixtures use the same text, layout, and font inputs for each color. They
check the actual generated underline geometry and retained Lab value,
byte-identical legacy RGBA output, and zero output for unsupported Lab
with non-opaque alpha. This is a native color-transport test, not a claim
that automatic underline positioning or the original archived page
matches Chromium.
