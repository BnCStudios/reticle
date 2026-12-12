# Pinned react.dev first-frame replay

This verifies the installed native renderer on the unchanged archived react.dev homepage, not on a substitute HTML page or a public-network request. It uses a scripts-off light first frame at 1280×800. The complete original HTML and CSS and the five exact stock fallback font files must be supplied by the caller. Their hashes are in `fixture.json`; no page or font bytes are embedded in the fixture.

```sh
python3 replay.py --native ./zig-out/bin/zig-styled-browser \
  --html /path/to/archived-react.html --css /path/to/archived-react.css \
  --regular /path/to/NotoSans-Regular.ttf --bold /path/to/NotoSans-Bold.ttf \
  --liberation-mono /path/to/LiberationMono-Regular.ttf \
  --dejavu-mono /path/to/DejaVuSansMono.ttf --italic /path/to/NotoSans-Italic.ttf \
  --out ./react-first-frame-run
```

The Linux replay sets its own real hard and soft stack limits to 8 MiB. The only server is a loopback listener: the archived document and one stylesheet return their original bytes, and 39 distinct initial image intents return their recorded empty unavailable outcomes, including two fixed hash aliases for original image optimizer query URLs. Any other request fails the gate. It checks the order of all 41 outcomes, the original source and full body extent, the native structured output and SVG digests, and the absence of a static action certificate. An alternate width, dark preference, and nonzero scroll must refuse without publishing a frame. These are explicit limitations, not demonstrations that real browser navigation or dark/scroll rendering match.

Outputs are the original native JSON, its SVG, and a receipt. The [Chromium and Zig side-by-side](../site-first-frame-react-candidate/react-side-by-side.png) is a separate reference artifact. The Zig image comes from rasterizing the SVG; the engine did not use Chromium to render the page. This replay adds one original first-frame checkpoint, not WPT or Test262 coverage.
