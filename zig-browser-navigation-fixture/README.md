# Bounded navigation engine (offline fixtures + live Sluice loopback)

A Zig 0.17.1 bounded navigation package with two cleanly separated execution
paths sharing the same URL/origin allowlist, redirect bounds, document parser,
per-(session, origin) marker store, and bounded per-(session, origin) KV
storage:

1. **Offline replay fixture (`navigation-fixture`, `src/navigation.zig`, `src/corpus.zig`):**
   Freestanding-safe (`aarch64-freestanding`) navigator over four embedded
   response routes and four acceptance cases with `external_io_operations == 0`.
2. **Live Sluice loopback (`navigation-loopback`, `src/loopback_nav.zig`, `src/loopback_cli.zig`):**
   Drives the same bounded navigation lifecycle over real IPv4 `127.0.0.1` TCP
   loopback sockets through the pinned Sluice HTTP/1.1 client, supporting live
   GETs, bounded same-origin redirects (`301`/`302`/`303`/`307`/`308`, up to 4
   hops, loop and cross-origin redirect rejection), zero-refetch Back/Forward,
   atomic rejected loads (4xx, 5xx, oversize, malformed, and socket timeout
   rollback preserving the committed frame, forward branch, and storage), and
   strict per-origin / per-session storage isolation.

Run:

```sh
zig build audit -j2 --summary all
zig build run
python3 -B test_manifest.py
```

Both modes enforce the same bounded HTML subset (UTF-8, one text-only title,
literal `<a href="...">Label</a>` links, 16 KiB body cap, 32-entry history cap)
and never send `Authorization`, `Proxy-Authorization`, or `Cookie` headers.
Interactive pages, credentials, cookies, cross-origin redirects, percent
encodings, and arbitrary URLs remain outside this slice.
