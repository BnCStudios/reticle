# reticle-media

Pure-Zig, zero-external-dependency bounded image decoder and header sniffer for the Zig headless browser stack.

## Scope

- **Intrinsic Header Probe (`src/probe.zig`)**: Allocation-free sniffing for PNG, JPEG (`SOF0`/`SOF2`/baseline/progressive), GIF (`GIF87a`/`GIF89a`), and WebP (`VP8 `, `VP8L`, `VP8X`) returning `{ format, width, height }` for layout geometry reservation before full decode.
- **Bounded PNG Decoder (`src/png.zig`)**: Strict signature and IEEE CRC-32 validation across `IHDR`, `PLTE`, `tRNS`, `IDAT`, and `IEND`; grayscale (1/2/4/8-bit), RGB (8-bit), indexed palette (1/2/4/8-bit), grayscale+alpha (8-bit), and RGBA (8-bit); bounded zlib/DEFLATE decompression via `std.compress.flate`; all 5 PNG scanline filters (None, Sub, Up, Average, Paeth); fail-closed dimension, pixel-budget, compressed-size, and decompression-overflow guards. Supports both allocator-backed `decode` and zero-heap `decodeInto`.
- **Bounded Baseline JPEG Decoder (`src/jpeg.zig`)**: Pure-Zig baseline/extended sequential DCT (`SOF0`/`SOF1`) decoder supporting 8-bit quantization tables (`DQT`), DC/AC Huffman tables (`DHT`), restart intervals and markers (`DRI`/`RST0..RST7`), interleaved scan decoding (`SOS`), fixed-point 8x8 IDCT, and grayscale + YCbCr 4:4:4 / 4:2:2 / 4:2:0 to RGBA8888 conversion. Enforces strict fail-closed dimension, pixel-budget, marker-count, table, and allocation bounds with zero panics on malformed or truncated inputs. Supports both allocator-backed `decodeJpeg` and zero-heap `decodeJpegInto`.
- **Scaled JPEGs**. `decodeJpegScaled` and `decodeJpegScaledInto` take a `JpegScale` of `.full`, `.half`, `.quarter` or `.eighth`. Single-scan baseline images with up to 2× subsampling per axis use a reduced IDCT. Dimensions round up and the original image must still fit `Limits`. Use `canScaleJpeg` to plan a buffer. Other supported images decode at full size. Multi-scan files, including progressive JPEGs, need the allocating API.
- **Image Auto-Sniffer & `data:` URI Decoder (`src/image.zig`)**: `decodeImage` / `decodeImageWithAlpha` auto-sniffs PNG and JPEG magic bytes under `Limits`; `decodeDataUri` / `decodeDataUriWithAlpha` decodes bounded `data:image/png;base64,...` and `data:image/jpeg;base64,...` URIs with pre-allocation size checks and strict signature verification.
- **RGBA8 Surface (`src/surface.zig`)**: Straight and premultiplied RGBA8 pixel buffer representation ready for Burin texture upload and raster compositing.
- **Freestanding Boundary (`src/freestanding.zig`)**: Verifies header probing, fixed-buffer PNG and JPEG decoding, and premultiplication compile cleanly for `aarch64-freestanding`.

## Verification

```bash
zig build audit --summary all
zig build freestanding -Doptimize=ReleaseSafe --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
```
