# Zig headless browser · local reference slice

Build with Zig 0.17.1: `zig build`. Run `zig build audit` for executable fixture tests, bounded-parser tests, formatting, and the freestanding DOM compile gate. If Zig’s dependency download cannot reach GitHub, run `sh tools/seed-cache.sh` with Git available, then rerun the build. The helper fetches only the three pinned commits and checks Zig’s package hashes.

```sh
zig-out/bin/zig-headless inspect fixtures/hello.html
zig-out/bin/zig-headless inspect-http fixtures/hello.http
zig-out/bin/zig-headless preview-svg fixtures/hello.html > hello.svg
```

`inspect` emits versioned, ordered JSON nodes with zero-based parent IDs. `inspect-http` uses Sluice to read a local saved response, not to connect to a server. `preview-svg` uses Burin's deterministic SVG exporter with a deliberately limited ASCII text layout. DOM tests use Sinebar for repeatability and allocation failures. The engine never follows links or fetches assets. Give the CLI only trusted local paths, not paths from untrusted agents or shared writable directories. It rejects nonregular inputs but cannot prevent a concurrent path replacement between the portable stat and open.

UTF-8 input is capped at 1 MiB, 16,384 nodes and 128 nesting levels. This is a strict subset; there is no WHATWG error recovery, character-reference decoding, style cascade, JavaScript, network navigation, images, or browser automation protocol. It is not a Chromium replacement or a benchmark result. Caisson is intentionally not in this offline path.

Burin draws text with outlines from DejaVu Sans Bold. They are in the built program and in
`fixtures/hello.expected.svg`, and every copy needs [their licence](LICENSE-dejavu.txt).
