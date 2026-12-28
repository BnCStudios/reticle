# zig-browser-fetch

HTTP and HTTPS requests under the rules of [`zig-browser-net`](../zig-browser-net/README.md). [Sluice](https://github.com/William-BnCRocks/sluice) carries them: name lookup, TCP, TLS 1.2 and 1.3, HTTP/1.1 and content codings, all in pure Zig. This is the only package that opens sockets, and only programs that do so should depend on it.

```zig
var network: fetch.Network = .init(gpa);
defer network.deinit(io);
var response = try fetch.fetch(gpa, io, "https://example.com/", .{ .policy = .public_web, .network = &network });
defer response.deinit();
```

A `Network` holds what requests share: the trusted roots, read once, and up to 32 open connections. Only `GET`, `HEAD` and `OPTIONS` use a connection again.

What is decided here and not by the transport:

- Every address of a name is checked on every hop, before anything is dialed, and so is the peer of a kept connection. One forbidden address refuses the name.
- Redirects are followed under `max_redirects`, loops are found, credentials and cookies stay with their origin, and `approve_redirect` lets the caller refuse any hop before it is looked up.
- Cookies out of the jar of [`zig-browser-storage`](../zig-browser-storage/README.md), cache, `Referer`, and limits on time, headers, body and decompression.

A response head may have 16 KiB and 128 headers. A request with headers of its own does not use the cache.

The tests need no network: their servers run on this machine, for HTTPS with a private CA made by `src/test_certificate.zig`.
