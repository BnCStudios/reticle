const std = @import("std");
const storage_mod = @import("storage");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const contexts = @import("contexts.zig");
const Request = @import("request.zig").Request;

/// Names the document that a frame shows, or will show.
pub const LoaderId = struct {
    number: u64,

    pub fn jsonStringify(id: LoaderId, json: anytype) !void {
        try json.print("\"loader-{d}\"", .{id.number});
    }
};

const Frame = struct {
    id: []const u8,
    loaderId: LoaderId,
    url: []const u8,
    domainAndRegistry: []const u8,
    securityOrigin: []const u8,
    mimeType: []const u8 = "text/html",
    secureContextType: []const u8,
    crossOriginIsolatedContextType: []const u8 = "NotIsolated",
    gatedAPIFeatures: []const []const u8 = &.{},
};

/// `origin` as `contexts.originOf` gives it.
pub fn frameOf(engine: *BrowserEngine, origin: []const u8) Frame {
    const st = engine.state;
    const own = &st.current_origin;
    return .{
        .id = st.devtools.frame_id,
        .loaderId = .{ .number = st.devtools.loader_seq },
        .url = st.current_url,
        .domainAndRegistry = if (own.is_opaque) "" else storage_mod.origin.registrableDomain(own.host) orelse "",
        .securityOrigin = origin,
        .secureContextType = if (own.is_opaque or std.mem.eql(u8, own.scheme, "http")) "InsecureScheme" else "Secure",
    };
}

pub fn getFrameTree(it: Request) ![]u8 {
    const origin = try contexts.originOf(it.engine);
    defer it.engine.state.allocator.free(origin);
    return it.answer(.{ .frameTree = .{ .frame = frameOf(it.engine, origin) } });
}
