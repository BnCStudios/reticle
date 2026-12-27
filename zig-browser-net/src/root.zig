//! The rules of the web's network layer. Nothing here opens a socket:
//! `zig-browser-fetch` does.
//!
//! Module map:
//! - policy.zig: which addresses may be reached
//! - url.zig: relative URL resolution and Referer
//! - content_type.zig: MIME type and charset of a response
//! - streaming.zig: bodies that are read or sent in pieces
//! - http_wire.zig: strict HTTP/1.1 and HTTP/2 parsing
//! - cookies.zig: cookie jar
//! - cache.zig: HTTP cache
//! - cors.zig: cross-origin checks
//! - forms.zig: form encoding

pub const policy = @import("policy.zig");
pub const cookies = @import("cookies.zig");
pub const url = @import("url.zig");
pub const cache = @import("cache.zig");
pub const content_type = @import("content_type.zig");
pub const forms = @import("forms.zig");
pub const http_wire = @import("http_wire.zig");
pub const cors = @import("cors.zig");
pub const streaming = @import("streaming.zig");

test {
    _ = policy;
    _ = content_type;
    _ = cookies;
    _ = url;
    _ = cache;
    _ = forms;
    _ = http_wire;
    _ = cors;
    _ = streaming;
    _ = @import("hostile_peer_tests.zig");
}
