//! What a redirect changes about the next request, and who may refuse it.

const Method = @import("request.zig").Method;
const ParsedUrl = @import("request_url.zig").ParsedUrl;

/// One redirect that is about to be followed.
pub const Redirect = struct {
    status: u16,
    from: *const ParsedUrl,
    to: *const ParsedUrl,
    /// The method of the next request.
    method: Method,
    cross_origin: bool,
    /// How many redirects of this request were followed before.
    followed: u8,
};

/// Decides on each redirect before anything is looked up or sent for it. An
/// error refuses it and is returned from the request.
pub const Approval = struct {
    ctx: ?*anyopaque = null,
    approve: *const fn (ctx: ?*anyopaque, redirect: *const Redirect) anyerror!void,
};

pub const RedirectTransition = struct {
    next_url: ParsedUrl,
    next_method: Method,
    keep_body: bool,
    cross_origin: bool,
    strip_authorization: bool,
    strip_cookie: bool,
};

pub fn isRedirectStatus(status: u16) bool {
    return switch (status) {
        301, 302, 303, 307, 308 => true,
        else => false,
    };
}

/// Evaluates a single HTTP redirect transition with RFC 9110 method/body rules,
/// scheme-downgrade protection, and cross-origin credential stripping.
pub fn evaluateRedirectTransition(
    arena: @import("std").mem.Allocator,
    current_url: *const ParsedUrl,
    status: u16,
    location: []const u8,
    current_method: Method,
    block_scheme_downgrade: bool,
) !RedirectTransition {
    const next_url = try ParsedUrl.resolveLocation(current_url, arena, location);
    if (block_scheme_downgrade and current_url.scheme == .https and next_url.scheme == .http) {
        return error.SchemeDowngradeBlocked;
    }

    const cross_origin = !current_url.sameOrigin(&next_url);
    const becomes_get = switch (status) {
        301, 302 => current_method == .POST,
        303 => current_method != .GET and current_method != .HEAD,
        else => false,
    };
    return .{
        .next_url = next_url,
        .next_method = if (becomes_get) .GET else current_method,
        .keep_body = !becomes_get,
        .cross_origin = cross_origin,
        .strip_authorization = cross_origin,
        .strip_cookie = cross_origin,
    };
}
