# Sluice loopback fixture

A Sluice HTTP/1.1 client for one owned local fixture. It accepts only a numeric
unprivileged port at the literal IPv4 loopback address and only requests
`GET /fixture`. It does not resolve DNS, follow redirects, load page resources,
persist state, or speak to outside origins. Only an uncompressed HTTP 200
HTML response is written to stdout.

Run `zig build audit` with Zig 0.17.1 and Python 3. The one-shot test server binds
an ephemeral loopback port, checks the request, and verifies success, byte and
time limits, redirects, media-type guards, and client disconnects. Any errors go to stderr, with
no partial HTML on stdout. This is a controlled fixture adapter, not general
browser networking.

Build with `zig build -Doptimize=ReleaseSafe`; run `zig-out/bin/sluice-loopback PORT`
only against an owned explicit local fixture.

The body cap is 16 KiB; each operation and idle progress are capped at 600 ms,
with a 900 ms overall deadline. The exact Sluice source revision and Zig package
hash are in `build.zig.zon`.
