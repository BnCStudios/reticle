//! `Fetch.takeResponseBodyAsStream` and `IO`: a client reads the body of an answer that it holds in
//! parts. The body stays where it is, so a stream ends when the client decides about the request.

const std = @import("std");
const json_rpc = @import("devtools").json_rpc;
const intercept = @import("intercept.zig");
const Request = @import("request.zig").Request;

const prefix = "body-";
const unknown = "Invalid stream handle";
/// More than this at once would only be streams that nobody closed.
const max_streams = 64;

pub const Stream = struct {
    number: u64,
    /// The request, as the interceptor knows it.
    request: u64,
    at: usize = 0,
};

fn bodyOf(it: Request, request: u64) ?[]const u8 {
    const interceptor = it.engine.state.options.interceptor orelse return null;
    return interceptor.body(interceptor.ctx, request);
}

pub fn take(it: Request) ![]u8 {
    const request = switch (try intercept.waiting(it)) {
        .refused => |text| return text,
        .id => |id| id,
    };
    if (bodyOf(it, request) == null) return it.refuse(intercept.no_body);
    const devtools = it.engine.state.devtools;
    const own = &devtools.interception;
    var i: usize = 0;
    while (i < own.streams.items.len) {
        if (bodyOf(it, own.streams.items[i].request) == null) _ = own.streams.orderedRemove(i) else i += 1;
    }
    if (own.streams.items.len >= max_streams) return it.refuse("Too many streams are open");
    const number = own.newId();
    var name: [prefix.len + 20]u8 = undefined;
    const text = try it.answer(.{ .stream = std.fmt.bufPrint(&name, prefix ++ "{d}", .{number}) catch unreachable });
    errdefer it.allocator.free(text);
    try own.streams.append(devtools.allocator, .{ .number = number, .request = request });
    return text;
}

fn indexOf(it: Request) ?usize {
    const number = std.mem.cutPrefix(u8, it.string("handle") orelse return null, prefix) orelse return null;
    const wanted = std.fmt.parseInt(u64, number, 10) catch return null;
    for (it.engine.state.devtools.interception.streams.items, 0..) |*stream, i| if (stream.number == wanted) return i;
    return null;
}

pub fn read(it: Request) ![]u8 {
    const i = indexOf(it) orelse return it.invalid(unknown);
    const streams = &it.engine.state.devtools.interception.streams;
    const stream = &streams.items[i];
    const body = bodyOf(it, stream.request) orelse {
        _ = streams.orderedRemove(i);
        return it.invalid(unknown);
    };
    const start = if (it.int("offset")) |at| @min(std.math.cast(usize, at) orelse return it.invalid("offset: a place in the stream is required"), body.len) else stream.at;
    const rest = body[start..];
    const part = if (it.int("size")) |size| rest[0..@min(std.math.cast(usize, size) orelse return it.invalid("size: a number of bytes is required"), rest.len)] else rest;
    var w: json_rpc.JsonWriter = .init(it.allocator);
    defer w.deinit();
    try w.raw("{\"base64Encoded\":true,\"data\":");
    try w.base64(part);
    try w.raw(if (part.len == rest.len) ",\"eof\":true}" else ",\"eof\":false}");
    const text = try json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
    stream.at = start + part.len;
    return text;
}

pub fn close(it: Request) ![]u8 {
    const i = indexOf(it) orelse return it.invalid(unknown);
    const text = try it.done();
    _ = it.engine.state.devtools.interception.streams.orderedRemove(i);
    return text;
}
