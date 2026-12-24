const std = @import("std");
const devtools_v2 = @import("devtools_v2");

const json_rpc = devtools_v2.json_rpc;

pub fn handlePageGetFrameTree(engine: anytype, allocator: std.mem.Allocator, req_id: ?i64) ![]u8 {
    const st = engine.state;
    const origin_str = try st.current_origin.serialize(allocator);
    defer allocator.free(origin_str);

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"frameTree\":{\"frame\":{\"id\":");
    try w.string(st.devtools.frame_id);
    try w.raw(",\"loaderId\":\"loader-");
    try w.int(st.devtools.loader_seq);
    try w.raw("\",\"url\":");
    try w.string(st.current_url);
    try w.raw(",\"securityOrigin\":");
    try w.string(origin_str);
    try w.raw(",\"mimeType\":\"text/html\"}}}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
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

    const b64_len = std.base64.standard.Encoder.calcSize(png_bytes.len);
    const b64 = try allocator.alloc(u8, b64_len);
    defer allocator.free(b64);
    _ = std.base64.standard.Encoder.encode(b64, png_bytes);

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"data\":");
    try w.string(b64);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}
