# reticle-fetch

HTTP and HTTPS requests under the rules of [`reticle-net`](../reticle-net/README.md). [Sluice](https://github.com/BnCStudios/sluice) carries them: name lookup, TCP, TLS 1.2 and 1.3, HTTP/1.1 and content codings, all in pure Zig. This is the only package that opens sockets, and only programs that do so should depend on it.

```zig
var network: fetch.Network = .init(gpa);
defer network.deinit(io);
var response = try fetch.fetch(gpa, io, "https://example.com/", .{ .policy = .public_web, .network = &network });
defer response.deinit();
```

A `Network` reads trusted roots once and shares idle connections across requests. A `GET`, `HEAD` or `OPTIONS` without a body can reuse a connection after a clean response. If Sluice discards surplus bytes or repairs a response head, it closes that connection.

If Sluice refuses a response head, the client can remove repeated identical `Content-Length` fields or drop the length when `Transfer-Encoding` is `chunked`. The original head must fit the caller's limits. Sluice parses the result again and closes the connection. Set `strict_framing` to refuse a length alongside chunked encoding.

What is decided here and not by the transport:

- Every address of a name is checked on every hop before anything is dialed. One forbidden address refuses the name.
- Redirects are followed under `max_redirects`, loops are found, credentials and cookies stay with their origin, and `approve_redirect` lets the caller refuse any hop before it is looked up.
- Cookies out of the jar of [`reticle-storage`](../reticle-storage/README.md), cache, `Referer`, and limits on time, headers, body and decompression.

A response head may have 16 KiB and 128 headers. A request with headers of its own does not use the cache.

The tests need no network: their servers run on this machine, for HTTPS with a private CA made by `src/test_certificate.zig`.
