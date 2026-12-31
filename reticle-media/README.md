# reticle-media

Pure-Zig, zero-external-dependency bounded image decoder and header sniffer for the Zig headless browser stack.

## Scope

- **Intrinsic Header Probe (`src/probe.zig`)**: Allocation-free sniffing for PNG, JPEG (`SOF0`/`SOF2`/baseline/progressive), GIF (`GIF87a`/`GIF89a`), and WebP (`VP8 `, `VP8L`, `VP8X`) returning `{ format, width, height }` for layout geometry reservation before full decode.
- **Bounded PNG Decoder (`src/png.zig`)**: Strict signature and IEEE CRC-32 validation across `IHDR`, `PLTE`, `tRNS`, `IDAT`, and `IEND`; grayscale (1/2/4/8-bit), RGB (8-bit), indexed palette (1/2/4/8-bit), grayscale+alpha (8-bit), and RGBA (8-bit); bounded zlib/DEFLATE decompression via `std.compress.flate`; all 5 PNG scanline filters (None, Sub, Up, Average, Paeth); fail-closed dimension, pixel-budget, compressed-size, and decompression-overflow guards. Supports both allocator-backed `decode` and zero-heap `decodeInto`.
- **Bounded Baseline JPEG Decoder (`src/jpeg.zig`)**: Pure-Zig baseline/extended sequential DCT (`SOF0`/`SOF1`) decoder supporting 8-bit quantization tables (`DQT`), DC/AC Huffman tables (`DHT`), restart intervals and markers (`DRI`/`RST0..RST7`), interleaved scan decoding (`SOS`), fixed-point 8x8 IDCT, and grayscale + YCbCr 4:4:4 / 4:2:2 / 4:2:0 to RGBA8888 conversion. Enforces strict fail-closed dimension, pixel-budget, marker-count, table, and allocation bounds with zero panics on malformed or truncated inputs. Supports both allocator-backed `decodeJpeg` and zero-heap `decodeJpegInto`.
- **Scaled JPEGs**. `decodeJpegScaled` and `decodeJpegScaledInto` take a `JpegScale` of `.full`, `.half`, `.quarter` or `.eighth`. Single-scan baseline images with up to 2× subsampling per axis use a reduced IDCT. Other supported images decode at full size. The original width and height must fit `Limits.max_width` and `Limits.max_height`. `max_pixels` applies to the decoded output, with each dimension rounded up. `canScaleJpeg` returns true when the headers allow scaling and the `.eighth` output fits. Larger outputs must still meet the pixel budget. Multi-scan files, including progressive JPEGs, need the allocating API.
- **GIF** (`src/gif.zig`) — `decodeGif` reads GIF87a and GIF89a, global and local palettes, LZW codes up to 12 bits, four-pass interlacing, and transparent indices. It renders the first image at its offset on the logical screen. The compressed image must include clear and end codes.
- **WebP** (`src/webp.zig`) — `decodeWebp` handles lossy VP8 key frames with normal and simple loop filtering, VP8L with all four inverse transforms, and extended VP8X with raw or compressed ALPH. For animation, it renders the first ANMF on a transparent canvas. The decoder ignores metadata and embedded color profiles.
- **Image dispatch** (`src/image.zig`) — `decodeImage` recognizes PNG, JPEG, GIF, and WebP by signature. `decodeDataUri` accepts their base64 image data URIs and checks the declared type against the bytes. Both enforce `Limits` and return straight RGBA. The format-specific entry points also accept `.premultiplied`.
- **RGBA8 Surface (`src/surface.zig`)**: Straight and premultiplied RGBA8 pixel buffer representation ready for Burin texture upload and raster compositing.
- **Freestanding Boundary (`src/freestanding.zig`)**: Verifies header probing, fixed-buffer PNG and JPEG decoding, and premultiplication compile cleanly for `aarch64-freestanding`.

GIF stops after the first image and leaves uncovered pixels transparent. The canvas grows to fit that image, subject to the same dimension and pixel limits. WebP checks chunk boundaries within the declared RIFF payload and skips later frames without decompressing their pixels. Neither decoder plays animations.

## Verification

```bash
zig build audit --summary all
zig build freestanding -Doptimize=ReleaseSafe --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
```
