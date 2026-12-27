const std = @import("std");
const devtools_mod = @import("devtools");
const storage_mod = @import("storage");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const contexts = @import("contexts.zig");
const Request = @import("request.zig").Request;

const json_rpc = devtools_mod.json_rpc;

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

pub fn handlePageNavigate(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const url = json_rpc.getStringParam(params, "url") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing url parameter");
    };

    const navigated = engine.navigateToRoute(url) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SsrfBlocked => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "Navigation blocked by SSRF policy"),
        error.InvalidUrl => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid URL"),
        else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err)),
    };
    if (!navigated) {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "URL not registered in routes");
    }

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"frameId\":");
    try w.string(st.devtools.frame_id);
    try w.raw(",\"loaderId\":\"loader-");
    try w.int(st.devtools.loader_seq);
    try w.raw("\"}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

pub fn handlePageCaptureScreenshot(engine: anytype, allocator: std.mem.Allocator, req_id: ?i64) ![]u8 {
    const png_bytes = try engine.renderPng(allocator);
    defer allocator.free(png_bytes);
    return json_rpc.formatDataResponse(allocator, req_id, png_bytes);
}
