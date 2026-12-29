# reticle-pdf

Writes a page that is laid out as a PDF, without anything from outside.

```zig
var options: pdf.Options = .{ .paper = .a4, .title = title, .links = .{ .ctx = engine, .resolve = resolve } };
const window = try options.window(1); // lay the page out for this one
const result = try pdf.write(gpa, try engine.ensureLayout(), options, &writer);
```

`write` takes a `render.PageContext` and leaves it as it was. The page fills the width of the paper with the
width of its window. So who wants another scale gives the page another window first. A page that is up to twice
as wide as its window shrinks to fit.

- Text has its fonts in the file, with only the glyphs in use, and says which letters they stand for.
- Boxes, borders, round corners, clips, transforms, opacity and `mix-blend-mode` are shapes and states.
- Gradients, blurred and inset shadows, filters, uneven round borders, and letters of fonts that do not
  allow to be passed on become pictures of that part, with one pixel for each CSS pixel.
- Links with `http`, `https`, `mailto` and `tel` addresses work, and those to a place in the document.
- Pages end between lines and never cut a picture, unless that would leave more than half of a page empty.
- There is no time stamp and nothing random in the file. `max_pages` and `max_bytes` limit it.

Missing: `@page`, `@media print` and `break-before`, headers and footers, an outline, tags for screen readers,
`position: fixed` on each page (it is on the first one), and JPEG files as they came: pictures are stored
without loss, so photos take more room than in Chrome.
