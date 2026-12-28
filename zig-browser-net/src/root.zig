//! The rules of the web's network layer. Nothing here opens a socket:
//! `zig-browser-fetch` does.
//!
//! Module map:
//! - policy.zig: which addresses may be reached
//! - url.zig: relative URL resolution and Referer
//! - content_type.zig: MIME type and charset of a response
//! - mime_type.zig: MIME types with their parameters
//! - charset.zig: bytes of a document to UTF-8
//! - cookies.zig: cookie jar
//! - cache.zig: HTTP cache
//! - forms.zig: form encoding

pub const policy = @import("policy.zig");
pub const cookies = @import("cookies.zig");
pub const url = @import("url.zig");
pub const cache = @import("cache.zig");
pub const content_type = @import("content_type.zig");
pub const mime_type = @import("mime_type.zig");
pub const charset = @import("charset.zig");
pub const forms = @import("forms.zig");

test {
    _ = policy;
    _ = content_type;
    _ = mime_type;
    _ = charset;
    _ = cookies;
    _ = url;
    _ = cache;
    _ = forms;
}
