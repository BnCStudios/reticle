//! The few operations on URLs that the runner needs. A URL without a scheme
//! and host is one of the first server: `/dom/a.html?b`.

const std = @import("std");

pub const host = "web-platform.test";
pub const other_host = "not-web-platform.test";
pub const origin = "http://" ++ host ++ ":8000";

pub const Parts = struct {
    path: []const u8,
    /// Without `?`.
    query: ?[]const u8,
};

/// Splits a URL without a scheme and drops the fragment.
pub fn split(url: []const u8) Parts {
    const end = std.mem.indexOfScalar(u8, url, '#') orelse url.len;
    const mark = std.mem.indexOfScalar(u8, url[0..end], '?') orelse return .{ .path = url[0..end], .query = null };
    return .{ .path = url[0..mark], .query = url[mark + 1 .. end] };
}

fn hasScheme(text: []const u8) bool {
    for (text, 0..) |c, i| switch (c) {
        ':' => return i > 0,
        'a'...'z', 'A'...'Z' => {},
        '0'...'9', '+', '-', '.' => if (i == 0) return false,
        else => return false,
    };
    return false;
}

/// `reference` as a document at `base` means it. `base` has no scheme. The
/// result has none either if it is on the first server. It never points into
/// `reference`, which is often an attribute of a page.
pub fn resolve(arena: std.mem.Allocator, base: []const u8, reference: []const u8) ![]const u8 {
    const ref = std.mem.trim(u8, reference, " \t\r\n\x0c");
    if (std.mem.cutPrefix(u8, ref, origin)) |rest| return resolve(arena, "/", if (rest.len == 0) "/" else rest);
    if (hasScheme(ref) or std.mem.startsWith(u8, ref, "//")) return arena.dupe(u8, ref);
    const from = split(base);
    if (ref.len == 0) return std.mem.concat(arena, u8, &.{ from.path, if (from.query != null) "?" else "", from.query orelse "" });
    if (ref[0] == '#') return std.mem.concat(arena, u8, &.{ from.path, if (from.query != null) "?" else "", from.query orelse "", ref });
    if (ref[0] == '?') return std.mem.concat(arena, u8, &.{ from.path, ref });
    const tail = std.mem.indexOfAny(u8, ref, "?#") orelse ref.len;
    const joined = if (ref[0] == '/')
        ref[0..tail]
    else
        try std.mem.concat(arena, u8, &.{ from.path[0 .. (std.mem.lastIndexOfScalar(u8, from.path, '/') orelse return error.InvalidBase) + 1], ref[0..tail] });
    return std.mem.concat(arena, u8, &.{ try removeDots(arena, joined), ref[tail..] });
}

fn removeDots(arena: std.mem.Allocator, path: []const u8) ![]const u8 {
    var kept: std.ArrayList([]const u8) = .empty;
    var parts = std.mem.splitScalar(u8, path[1..], '/');
    var ends_in_directory = false;
    while (parts.next()) |part| {
        ends_in_directory = true;
        if (std.mem.eql(u8, part, "..")) {
            _ = kept.pop();
        } else if (!std.mem.eql(u8, part, ".")) {
            try kept.append(arena, part);
            ends_in_directory = false;
        }
    }
    var out: std.ArrayList(u8) = .empty;
    for (kept.items) |part| {
        try out.append(arena, '/');
        try out.appendSlice(arena, part);
    }
    if (ends_in_directory) try out.append(arena, '/');
    return out.items;
}

/// Decodes `%41`. Anything malformed stays as it is.
pub fn decodePercent(arena: std.mem.Allocator, text: []const u8, plus_is_space: bool) ![]const u8 {
    const out = try arena.alloc(u8, text.len);
    var n: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (n += 1) {
        if (text[i] == '%' and i + 2 < text.len and std.ascii.isHex(text[i + 1]) and std.ascii.isHex(text[i + 2])) {
            out[n] = std.fmt.parseInt(u8, text[i + 1 ..][0..2], 16) catch unreachable;
            i += 3;
        } else {
            out[n] = if (plus_is_space and text[i] == '+') ' ' else text[i];
            i += 1;
        }
    }
    return out[0..n];
}

/// The first value of a name in a query, decoded. As in upstream's server, a
/// name without a value is not there.
pub fn queryValue(arena: std.mem.Allocator, query: []const u8, name: []const u8) !?[]const u8 {
    var pairs = std.mem.tokenizeScalar(u8, query, '&');
    while (pairs.next()) |pair| {
        const mark = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        if (mark + 1 == pair.len) continue;
        if (std.mem.eql(u8, try decodePercent(arena, pair[0..mark], true), name)) return try decodePercent(arena, pair[mark + 1 ..], true);
    }
    return null;
}
