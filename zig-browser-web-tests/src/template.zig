//! `{{host}}` and the like in `.sub.` files, as upstream's `sub` pipe fills them in.

const std = @import("std");
const markup = @import("markup.zig");
const urls = @import("urls.zig");

pub const Header = struct { name: []const u8, value: []const u8 };

/// The request whose answer is filled in.
pub const Context = struct {
    host: []const u8 = urls.host,
    port: u16 = 8000,
    path: []const u8,
    query: ?[]const u8,
    headers: []const Header = &.{},
    /// Makes every `uuid()` of a run different, and the same in the next run.
    serial: *u64,

    pub fn header(self: Context, name: []const u8) ?[]const u8 {
        for (self.headers) |h| if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
        return null;
    }
};

const Error = error{ OutOfMemory, BadTemplate };

pub fn fill(arena: std.mem.Allocator, text: []const u8, escape: bool, context: Context) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var names: std.StringHashMapUnmanaged([]const u8) = .empty;
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, text, from, "{{")) |open| {
        const close = std.mem.indexOfScalarPos(u8, text, open + 2, '}') orelse break;
        if (!std.mem.startsWith(u8, text[close..], "}}")) {
            try out.appendSlice(arena, text[from .. close + 1]);
            from = close + 1;
            continue;
        }
        try out.appendSlice(arena, text[from..open]);
        const value = try valueOf(arena, &names, std.mem.trim(u8, text[open + 2 .. close], " "), context);
        try out.appendSlice(arena, if (escape) try markup.escape(arena, value) else value);
        from = close + 2;
    }
    try out.appendSlice(arena, text[from..]);
    return out.items;
}

fn valueOf(arena: std.mem.Allocator, names: *std.StringHashMapUnmanaged([]const u8), whole: []const u8, context: Context) Error![]const u8 {
    if (whole.len > 0 and whole[0] == '$') {
        const colon = std.mem.indexOfScalar(u8, whole, ':') orelse return names.get(whole[1..]) orelse error.BadTemplate;
        const value = try expression(arena, whole[colon + 1 ..], context);
        try names.put(arena, whole[1..colon], value);
        return value;
    }
    return names.get(whole) orelse expression(arena, whole, context);
}

fn expression(arena: std.mem.Allocator, text: []const u8, context: Context) Error![]const u8 {
    const end = std.mem.indexOfAny(u8, text, "[(") orelse text.len;
    const field = text[0..end];
    if (std.mem.eql(u8, field, "host")) return urls.host;
    if (std.mem.eql(u8, field, "uuid")) {
        context.serial.* += 1;
        return std.fmt.allocPrint(arena, "00000000-0000-4000-8000-{x:0>12}", .{context.serial.*});
    }
    var keys: [2][]const u8 = @splat("");
    var count: usize = 0;
    var rest = text[end..];
    while (rest.len > 0) : (count += 1) {
        const close = std.mem.indexOfScalar(u8, rest, ']') orelse return error.BadTemplate;
        if (rest[0] != '[' or count == keys.len) return error.BadTemplate;
        keys[count] = rest[1..close];
        rest = rest[close + 1 ..];
    }
    if (std.mem.eql(u8, field, "hosts")) return domain(arena, if (std.mem.eql(u8, keys[0], "alt")) urls.other_host else urls.host, keys[1]);
    if (std.mem.eql(u8, field, "domains")) return domain(arena, urls.host, keys[0]);
    if (std.mem.eql(u8, field, "ports")) return port(keys[0], keys[1]);
    if (std.mem.eql(u8, field, "GET")) return try urls.queryValue(arena, context.query orelse "", keys[0]) orelse error.BadTemplate;
    if (std.mem.eql(u8, field, "headers")) return context.header(keys[0]) orelse error.BadTemplate;
    if (std.mem.eql(u8, field, "location")) {
        const key = std.meta.stringToEnum(enum { server, scheme, host, hostname, port, path, pathname, query }, keys[0]) orelse return error.BadTemplate;
        return switch (key) {
            .server => std.fmt.allocPrint(arena, "http://{s}:{d}", .{ context.host, context.port }),
            .scheme => "http",
            .host => std.fmt.allocPrint(arena, "{s}:{d}", .{ context.host, context.port }),
            .hostname => context.host,
            .port => std.fmt.allocPrint(arena, "{d}", .{context.port}),
            .path, .pathname => context.path,
            .query => std.fmt.allocPrint(arena, "?{s}", .{context.query orelse ""}),
        };
    }
    return error.BadTemplate;
}

fn domain(arena: std.mem.Allocator, base: []const u8, sub: []const u8) Error![]const u8 {
    if (sub.len == 0) return base;
    const label = if (std.mem.eql(u8, sub, "天気の良い日")) "xn--n8j6ds53lwwkrqhv28a" else if (std.mem.eql(u8, sub, "élève")) "xn--lve-6lad" else sub;
    return std.fmt.allocPrint(arena, "{s}.{s}", .{ label, base });
}

fn port(scheme: []const u8, index: []const u8) Error![]const u8 {
    const known = [_]struct { []const u8, [2][]const u8 }{
        .{ "http", .{ "8000", "8001" } }, .{ "https", .{ "8443", "8444" } }, .{ "ws", .{ "8002", "8003" } },
        .{ "wss", .{ "8445", "8446" } },  .{ "h2", .{ "9000", "9001" } },
    };
    const n = std.fmt.parseInt(usize, index, 10) catch return error.BadTemplate;
    for (known) |entry| if (std.mem.eql(u8, entry[0], scheme) and n < 2) return entry[1][n];
    // Nothing listens there, as nothing listens for the others above but the first.
    return "8447";
}
