# zig-browser-net

The rules of the web's network layer, in pure Zig: which addresses may be reached, how URLs resolve, and what cookies and caches keep. Nothing here opens a socket or needs an operating system; [`zig-browser-fetch`](../zig-browser-fetch/README.md) sends the requests.

The top of `src/root.zig` says what belongs in each file. The main ones:

- **`src/policy.zig`**: fails closed. `loopback_only` is the default; `public_web` blocks loopback, private, link-local, metadata, CGNAT, multicast and reserved addresses, also inside IPv6 addresses (mapped, NAT64, 6to4, Teredo).
- **`src/url.zig`**: relative URLs, `<base href>`, normalization, `http` and `https` only, and the `Referer` of `strict-origin-when-cross-origin`.
- **`src/cookies.zig`**: a jar of 64 cookies without heap memory, with `Domain`, `Path`, `Max-Age`, `Secure`, `HttpOnly` and `SameSite`.
- **`src/cache.zig`**: an HTTP cache with limits on entries and bytes, `Cache-Control`, `ETag` revalidation and `Vary`.
- **`src/forms.zig`**: `application/x-www-form-urlencoded`.
