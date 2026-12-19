# zig-browser-media-v1

Pure-Zig, zero-external-dependency bounded image decoder and header sniffer for the Zig headless browser stack.

## Scope

- **Intrinsic Header Probe (`src/probe.zig`)**: Allocation-free sniffing for PNG, JPEG (`SOF0`/`SOF2`/baseline/progressive), GIF (`GIF87a`/`GIF89a`), and WebP (`VP8 `, `VP8L`, `VP8X`) returning `{ format, width, height }` for layout geometry reservation before full decode.
- **Bounded PNG Decoder (`src/png.zig`)**: Strict signature and IEEE CRC-32 validation across `IHDR`, `PLTE`, `tRNS`, `IDAT`, and `IEND`; grayscale (1/2/4/8-bit), RGB (8-bit), indexed palette (1/2/4/8-bit), grayscale+alpha (8-bit), and RGBA (8-bit); bounded zlib/DEFLATE decompression via `std.compress.flate`; all 5 PNG scanline filters (None, Sub, Up, Average, Paeth); fail-closed dimension, pixel-budget, compressed-size, and decompression-overflow guards. Supports both allocator-backed `decode` and zero-heap `decodeInto`.
- **RGBA8 Surface (`src/surface.zig`)**: Straight and premultiplied RGBA8 pixel buffer representation ready for Burin texture upload and raster compositing.
- **Freestanding Boundary (`src/freestanding.zig`)**: Verifies header probing, fixed-buffer PNG decoding, and premultiplication compile cleanly for `aarch64-freestanding`.

## Verification

```bash
zig build audit --summary all
zig build freestanding -Doptimize=ReleaseSafe --summary all
zig build test -Doptimize=ReleaseSafe --summary all
```
