# zig-browser-storage-v2

Standalone, bounded, pure-Zig 0.17.1 web storage, security policy, and origin runtime with zero C/libc or external dependencies.

## Modules

The top of `src/root.zig` says what belongs in each file. The main ones:

- `src/origin.zig`: Strict RFC 6454 `Origin` tuple (`scheme`, `host`, `port`, opaque origin), URL parsing, public suffix / eTLD+1 extraction, same-origin, and schemeful same-site checks.
- `src/policy.zig`: Fail-closed CORS preflight and actual response validator (including wildcard + credentials rejection) and Content-Security-Policy (CSP) parser, enforcer (`default-src`, `script-src`, `style-src`, `img-src`, `connect-src`, `frame-ancestors`, `'none'`, `'self'`, `'unsafe-inline'`, `'nonce-...'`, scheme/host sources), and violation recorder.
- `src/cookie.zig`: RFC 6265 cookie jar with `Set-Cookie` parsing (`Expires`, `Max-Age`, `Domain`, `Path`, `Secure`, `HttpOnly`, `SameSite`, `__Secure-` / `__Host-` prefix invariants), virtual-clock expiration, bounded per-origin/global eviction, and HTTP `Cookie` vs. script `document.cookie` isolation.
- `src/storage.zig`: Origin-partitioned `localStorage` and `sessionStorage` with configurable per-origin byte quotas (5 MiB default) and a bounded storage event log.
- `src/snapshot.zig`: Versioned, length-checked binary profile snapshot serialization and fail-closed restore for cookies, `localStorage`, and per-origin permissions.
- `src/tests.zig`: Security invariant tests, snapshot round-trip and corruption tests, and `FailingAllocator` OOM sweep.

## Verification
```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
zig build freestanding
```
