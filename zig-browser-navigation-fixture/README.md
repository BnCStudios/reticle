# Bounded navigation engine (offline fixtures + live Sluice loopback)

A Zig 0.17.1 bounded navigation package with two cleanly separated execution
paths sharing the same URL/origin allowlist, redirect bounds, document parser,
and per-(session, origin) marker store:

1. **Offline replay fixture (`navigation-fixture`, `src/navigation.zig`, `src/corpus.zig`):**
   Freestanding-safe (`aarch64-freestanding`) navigator over four embedded
   response routes and four acceptance cases with `external_io_operations == 0`.
2. **Live Sluice loopback (`navigation-loopback`, `src/loopback_nav.zig`, `src/loopback_cli.zig`):**
   Drives the same bounded navigation lifecycle over real IPv4 `127.0.0.1` TCP
   loopback sockets through the pinned Sluice HTTP/1.1 client, supporting live
   GETs, bounded same-origin redirects (up to 4 hops, loop rejection,
   cross-origin redirect rejection), zero-refetch Back/Forward, atomic rejected
   loads that preserve the committed frame and forward branch, and per-origin /
   per-session marker isolation.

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
