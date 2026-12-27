# zig-browser-net

The rules of the web's network layer, in pure Zig: which addresses may be reached, how URLs resolve, what cookies and caches keep, and what CORS allows. Nothing here opens a socket or needs an operating system; [`zig-browser-fetch`](../zig-browser-fetch/README.md) sends the requests.

The top of `src/root.zig` says what belongs in each file. The main ones:

- **`src/policy.zig`**: fails closed. `loopback_only` is the default; `public_web` blocks loopback, private, link-local, metadata, CGNAT, multicast and reserved addresses, also as IPv4-mapped IPv6.
- **`src/url.zig`**: relative URLs, `<base href>`, normalization, `http` and `https` only, and the `Referer` of `strict-origin-when-cross-origin`.
- **`src/cookies.zig`**: a jar of 64 cookies without heap memory, with `Domain`, `Path`, `Max-Age`, `Secure`, `HttpOnly` and `SameSite`.
- **`src/cache.zig`**: an HTTP cache with limits on entries and bytes, `Cache-Control`, `ETag` revalidation and `Vary`.
- **`src/cors.zig`**, **`src/http_wire.zig`**, **`src/streaming.zig`**: cross-origin checks, strict HTTP/1.1 and HTTP/2 parsing, and bodies in pieces.
- **`src/forms.zig`**: `application/x-www-form-urlencoded`.
