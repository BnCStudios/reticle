# zig-browser-net-v1

Bounded, TigerStyle HTTP/1.1 + HTTPS/TLS 1.3 network layer in Zig 0.17.1 with fail-closed SSRF protection, WHATWG-style relative URL resolution, bounded per-origin HTTP caching, form/subresource helpers, transfer/content decoding, and a fixed-capacity per-origin cookie jar.

## Modules

The top of `src/root.zig` says what belongs in each file. The main ones:

1. **`src/policy.zig`** — Network policy gate: fail-closed `Policy.loopback_only` by default; explicit opt-in `Policy.public_web` blocks loopback, RFC 1918 (`10/8`, `172.16/12`, `192.168/16`), link-local/metadata (`169.254/16`), CGNAT (`100.64/10`), multicast/reserved IPv4, and IPv6 `::`, `::1`, `fc00::/7`, `fe80::/10`, `ff00::/8`, plus IPv4-mapped `::ffff:0:0/96` private ranges.
2. **`src/decode.zig`** — Strict RFC 9112 bounded `Transfer-Encoding: chunked` decoder (with incremental completion detection), bounded `Content-Encoding: gzip` / `deflate` decompression with anti-zip-bomb `error.DecompressionOverflow` enforcement, and `Content-Type` MIME + charset parser.
3. **`src/cookies.zig`** — Fixed-capacity (64-entry, zero-heap) per-origin cookie jar parsing `Set-Cookie` (`Domain`, `Path`, `Max-Age`, `Secure`, `HttpOnly`, `SameSite=Strict|Lax|None`) with saturating `Max-Age`, domain isolation, expired-entry reclamation, and LRU eviction.
4. **`src/url.zig`** — WHATWG-style relative URL resolver (`Url.parse`, `Url.resolve`, `Url.resolveWithBaseHref`) supporting absolute, scheme-relative (`//`), root-relative (`/`), path-relative (`../`, `./`), query-only (`?`), fragment-only (`#`), and `<base href>` resolution with dot-segment normalization, default port stripping (`:80`/`:443`), percent-encoding normalization, fail-closed `http`/`https` scheme enforcement (rejecting `javascript:`/`file:`/`data:`/etc.), and `strict-origin-when-cross-origin` `Referer` computation.
5. **`src/cache.zig`** — Fixed-budget per-origin in-memory HTTP cache (`HttpCache`) enforcing entry-count and total-byte caps with LRU eviction, `Cache-Control` (`no-store`, `no-cache`, `max-age`, `private`, `public`, `must-revalidate`), `ETag` / `If-None-Match` conditional revalidation (`304 Not Modified` header merge & freshness refresh), and `Vary` awareness (rejecting `Vary: *` and isolating header variants).
6. **`src/client.zig`** — HTTP/1.1 + HTTPS/TLS 1.3 (`std.crypto.tls.Client` with SNI and CA bundle verification) client with enforced end-to-end deadlines, concurrent DNS-to-IP policy enforcement before dial, opt-in `HttpCache` integration with `304 Not Modified` revalidation, `Referer` downgrade/stripping on redirects, 1xx informational response skipping, strict `Content-Length` / chunked framing, bounded redirects with RFC 9110 method downgrade rules (`301`/`302`/`303` vs `307`/`308`), automatic cookie jar round-trips, and bounded chunked/compressed body decoding.
7. **`src/forms.zig`** — `application/x-www-form-urlencoded` serializer (`encodeFormUrlEncoded`, `encodeFormUrlEncodedAlloc`), HTML `<form>` GET/POST submission helper (`submitForm`), and bounded subresource fetch helper (`fetchSubresource`) respecting `<base href>`, `Referer` policy, and `Policy` SSRF gates.

## Verification

```bash
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
zig build
```
