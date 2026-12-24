//! Module map:
//! - policy.zig: which addresses may be reached
//! - url.zig: relative URL resolution and Referer
//! - request_url.zig: the URL of one request and the target of a redirect
//! - request.zig: options, redirect rules and response of a request
//! - client.zig: `fetch`: redirects, cookies and cache around single hops
//! - connection.zig: one hop: name lookup, address check, deadline, TCP and TLS
//! - http1_exchange.zig: one HTTP/1.1 request and response on an open connection
//! - decode.zig: chunked and compressed bodies, and content types
//! - streaming.zig: bodies that are read or sent in pieces
//! - http_wire.zig: strict HTTP/1.1 and HTTP/2 parsing
//! - cookies.zig: cookie jar
//! - cache.zig: HTTP cache
//! - cors.zig: cross-origin checks
//! - forms.zig: form encoding and subresource fetches
//! - client_tests.zig: loopback server and tests of `client.zig`

pub const policy = @import("policy.zig");
pub const cookies = @import("cookies.zig");
pub const url = @import("url.zig");
pub const cache = @import("cache.zig");
pub const client = @import("client.zig");
pub const forms = @import("forms.zig");
pub const http_wire = @import("http_wire.zig");
pub const cors = @import("cors.zig");
pub const streaming = @import("streaming.zig");

test {
    _ = policy;
    _ = @import("decode.zig");
    _ = cookies;
    _ = url;
    _ = cache;
    _ = client;
    _ = forms;
    _ = http_wire;
    _ = cors;
    _ = streaming;
    _ = @import("hostile_peer_tests.zig");
}
