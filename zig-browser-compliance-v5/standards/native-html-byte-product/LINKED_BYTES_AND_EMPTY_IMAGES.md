# Linked CSS bytes and unavailable image layout

The raw CSS identity is checked before recognizing the UTF-8 BOM. The
current bounded profile accepts one verified UTF-8 prefix and remains
closed on unsupported encodings; the original document encoding and MIME
gates are not replaced. See `linked_css_bom_product.py --help`.
The ordinary styled HTML encoder gate is `verify-html-byte-product`.

Run `zig-browser-styled-runtime-v3/tests/unavailable_image_product.py
--renderer "$NATIVE" --chromium "$CHROME" --output result.json` with the
existing Python, Chromium and Inkscape test dependencies. The two positive
documents retain a real 14×14 replaced box after authenticated empty
404 or 410 responses, place the next block below it, and paint no image
ink. Nine unproved source/style cases emit no frame. This is not a claim
about generic missing-image icons, nested layout, or the original Vercel
page. The linked-container and image broker authorities are not merged.
