//! `data:` addresses, which have their content in them.

const std = @import("std");

pub const Content = struct {
    media_type: []const u8,
    /// What an address without a type says of it anyway, as `;charset=x`. Text it is in any case.
    parameters: []const u8 = "",
    /// Owned by the caller.
    body: []u8,
};

pub fn isDataUrl(url: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(url, "data:");
}

/// Null when it is none, or is not well formed.
pub fn decode(allocator: std.mem.Allocator, url: []const u8) std.mem.Allocator.Error!?Content {
    if (!isDataUrl(url)) return null;
    const rest = url["data:".len..];
    const comma = std.mem.indexOfScalar(u8, rest, ',') orelse return null;
    var media_type = std.mem.trim(u8, rest[0..comma], " ");
    const encoded = rest[comma + 1 .. std.mem.indexOfScalarPos(u8, rest, comma, '#') orelse rest.len];
    const is_base64 = blk: {
        const semicolon = std.mem.lastIndexOfScalar(u8, media_type, ';') orelse break :blk false;
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, media_type[semicolon + 1 ..], " "), "base64")) break :blk false;
        media_type = media_type[0..semicolon];
        break :blk true;
    };
    const parameters = if (media_type.len > 0 and media_type[0] == ';') media_type else "";
    if (media_type.len == 0 or parameters.len > 0) media_type = "text/plain;charset=US-ASCII";
    const text = try unescape(allocator, encoded);
    if (!is_base64) return .{ .media_type = media_type, .parameters = parameters, .body = text };
    defer allocator.free(text);
    const body = try fromBase64(allocator, text) orelse return null;
    return .{ .media_type = media_type, .parameters = parameters, .body = body };
}

fn unescape(allocator: std.mem.Allocator, text: []const u8) ![]u8 {
    const out = try allocator.alloc(u8, text.len);
    var len: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (len += 1) {
        const byte = if (text[i] == '%' and i + 2 < text.len) std.fmt.parseInt(u8, text[i + 1 ..][0..2], 16) catch null else null;
        // `parseInt` also takes a sign.
        const is_escape = byte != null and std.ascii.isHex(text[i + 1]);
        out[len] = if (is_escape) byte.? else text[i];
        i += if (is_escape) 3 else 1;
    }
    return shrink(allocator, out, len);
}

fn shrink(allocator: std.mem.Allocator, out: []u8, len: usize) ![]u8 {
    if (allocator.resize(out, len)) return out[0..len];
    defer allocator.free(out);
    return try allocator.dupe(u8, out[0..len]);
}

/// Infra, "forgiving-base64 decode".
pub fn fromBase64(allocator: std.mem.Allocator, text: []const u8) !?[]u8 {
    const digits = try allocator.alloc(u8, text.len);
    defer allocator.free(digits);
    var len: usize = 0;
    for (text) |c| if (std.mem.indexOfScalar(u8, " \t\n\r\x0c", c) == null) {
        digits[len] = c;
        len += 1;
    };
    if (len % 4 == 0) for (0..2) |_| if (len > 0 and digits[len - 1] == '=') {
        len -= 1;
    };
    const decoder = std.base64.standard_no_pad.Decoder;
    if (len % 4 == 1) return null;
    const out = try allocator.alloc(u8, len / 4 * 3 + (len % 4) * 3 / 4);
    var bits: u32 = 0;
    var written: usize = 0;
    for (digits[0..len], 0..) |c, i| {
        const value = decoder.char_to_index[c];
        if (value >= 64) {
            allocator.free(out);
            return null;
        }
        bits = bits << 6 | value;
        if (i % 4 == 0) continue;
        out[written] = @truncate(bits >> @intCast(6 - 2 * (i % 4)));
        written += 1;
    }
    return out;
}

test "data URLs have a type and content" {
    const testing = std.testing;
    for ([_]struct { []const u8, []const u8, ?[]const u8 }{
        .{ "data:text/javascript,a%20%2b+b%zz%", "text/javascript", "a ++b%zz%" },
        .{ "DATA:text/css;charset=x;BASE64,YWJj#d", "text/css;charset=x", "abc" },
        .{ "data:;base64,YW%4A\nj", "text/plain;charset=US-ASCII", "abc" },
        .{ "data:;base64,YQ==", "text/plain;charset=US-ASCII", "a" },
        .{ "data:,", "text/plain;charset=US-ASCII", "" },
        .{ "data:;base64,YWJjZ", "", null },
        .{ "data:;base64,Y=Jj", "", null },
        .{ "data:text/css", "", null },
        .{ "http://a/,", "", null },
    }) |case| {
        const url, const media_type, const body = case;
        const content = try decode(testing.allocator, url) orelse {
            try testing.expectEqual(null, body);
            continue;
        };
        defer testing.allocator.free(content.body);
        try testing.expectEqualStrings(media_type, content.media_type);
        try testing.expectEqualStrings(body.?, content.body);
    }
}
