//! Headers of a request that a caller makes, and of a response with what is
//! read out of them.

const std = @import("std");
const net = @import("net");

pub const Header = struct {
    name: []const u8,
    value: []const u8,
};

/// Headers of a response and the text that they are pieces of.
pub const HeaderBlock = struct {
    text: []u8 = &.{},
    items: []Header = &.{},
    /// What follows the status on its line, for example `Not Found`.
    reason: []const u8 = "",

    /// Copies `head`, which ends its status line with CRLF. `found` are slices of it.
    pub fn copy(gpa: std.mem.Allocator, head: []const u8, found: anytype) std.mem.Allocator.Error!HeaderBlock {
        const text = try gpa.dupe(u8, head);
        errdefer gpa.free(text);
        const items = try gpa.alloc(Header, found.len);
        for (items, found) |*item, header| item.* = .{ .name = moved(text, head, header.name), .value = moved(text, head, header.value) };
        const line = text[0 .. std.mem.indexOf(u8, text, "\r\n") orelse text.len];
        var words = std.mem.splitScalar(u8, line, ' ');
        _ = words.first();
        _ = words.next();
        return .{ .text = text, .items = items, .reason = words.rest() };
    }

    fn moved(text: []const u8, head: []const u8, piece: []const u8) []const u8 {
        if (piece.len == 0) return "";
        return text[@intFromPtr(piece.ptr) - @intFromPtr(head.ptr) ..][0..piece.len];
    }

    pub fn deinit(self: *HeaderBlock, gpa: std.mem.Allocator) void {
        gpa.free(self.text);
        gpa.free(self.items);
        self.* = .{};
    }

    /// The first one with this name.
    pub fn get(self: *const HeaderBlock, name: []const u8) ?[]const u8 {
        var all = self.each(name);
        return all.next();
    }

    pub fn last(self: *const HeaderBlock, name: []const u8) ?[]const u8 {
        var found: ?[]const u8 = null;
        var all = self.each(name);
        while (all.next()) |value| found = value;
        return found;
    }

    pub fn each(self: *const HeaderBlock, name: []const u8) Values {
        return .{ .items = self.items, .name = name };
    }

    pub const Values = struct {
        items: []const Header,
        name: []const u8,

        pub fn next(self: *Values) ?[]const u8 {
            while (self.items.len != 0) {
                const item = self.items[0];
                self.items = self.items[1..];
                if (std.ascii.eqlIgnoreCase(item.name, self.name)) return item.value;
            }
            return null;
        }
    };

    pub fn cacheControl(self: *const HeaderBlock) net.cache.CacheControl {
        var out: net.cache.CacheControl = .{};
        var all = self.each("cache-control");
        while (all.next()) |value| out.merge(value);
        return out;
    }

    /// Empty for one that is longer than the cache can hold.
    pub fn etag(self: *const HeaderBlock) []const u8 {
        const value = self.last("etag") orelse return "";
        return if (value.len <= net.cache.max_etag_bytes) value else "";
    }

    /// All `Vary` headers as one. One that does not fit is `*`, which no later request matches.
    pub fn vary(self: *const HeaderBlock, out: *[net.cache.max_vary_header_bytes]u8) []const u8 {
        return joined(self, "vary", out) catch "*";
    }

    fn joined(self: *const HeaderBlock, name: []const u8, out: []u8) std.Io.Writer.Error![]const u8 {
        var w: std.Io.Writer = .fixed(out);
        var all = self.each(name);
        while (all.next()) |value| {
            if (value.len == 0) continue;
            if (w.end != 0) try w.writeAll(", ");
            try w.writeAll(value);
        }
        return w.buffered();
    }

    /// Every `Content-Security-Policy`, joined with ", ". Null when none has text.
    pub fn securityPolicy(self: *const HeaderBlock, gpa: std.mem.Allocator) std.mem.Allocator.Error!?[]u8 {
        const name = "content-security-policy";
        var size: usize = 0;
        var all = self.each(name);
        while (all.next()) |value| {
            if (value.len != 0) size += value.len + ", ".len;
        }
        if (size == 0) return null;
        const out = try gpa.alloc(u8, size - ", ".len);
        _ = joined(self, name, out) catch unreachable;
        return out;
    }
};

/// Whether the text can be sent as one header value and nothing else.
pub fn isValue(text: []const u8) bool {
    for (text) |byte| if ((byte < ' ' and byte != '\t') or byte == 0x7f) return false;
    return true;
}

/// Whether a caller may send this header.
pub fn isOwn(header: Header) bool {
    if (header.name.len == 0 or !isValue(header.value)) return false;
    for (header.name) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and std.mem.indexOfScalar(u8, "!#$%&'*+-.^_`|~", byte) == null) return false;
    }
    for ([_][]const u8{ "host", "connection", "content-length", "transfer-encoding" }) |made| {
        if (std.ascii.eqlIgnoreCase(header.name, made)) return false;
    }
    return true;
}

test "what a response says is read from repeated headers and survives the copy" {
    const gpa = std.testing.allocator;
    const head = "HTTP/1.1 404 Not Found\r\nVary: a\r\nVARY: b\r\nETag: \"1\"\r\nEtag: \"2\"\r\nX: \r\nCache-Control: max-age=5\r\ncache-control: private\r\n\r\n".*;
    var found: [7]Header = undefined;
    var lines = std.mem.splitSequence(u8, &head, "\r\n");
    _ = lines.next();
    for (&found) |*item| {
        const line = lines.next().?;
        const colon = std.mem.indexOfScalar(u8, line, ':').?;
        item.* = .{ .name = line[0..colon], .value = line[colon + 2 ..] };
    }
    var block: HeaderBlock = try .copy(gpa, &head, &found);
    defer block.deinit(gpa);
    try std.testing.expect(block.items[0].name.ptr != found[0].name.ptr);
    try std.testing.expectEqualStrings("Not Found", block.reason);
    try std.testing.expectEqualStrings("a", block.get("vary").?);
    var out: [net.cache.max_vary_header_bytes]u8 = undefined;
    try std.testing.expectEqualStrings("a, b", block.vary(&out));
    try std.testing.expectEqualStrings("\"2\"", block.etag());
    try std.testing.expectEqualStrings("", block.get("x").?);
    try std.testing.expectEqual(null, block.get("y"));
    try std.testing.expectEqual(5, block.cacheControl().max_age);
    try std.testing.expect(block.cacheControl().is_private);
    try std.testing.expectEqual(null, try block.securityPolicy(gpa));

    const long: [net.cache.max_vary_header_bytes]u8 = @splat('v');
    found[1].value = &long;
    block.items[1].value = &long;
    try std.testing.expectEqualStrings("*", block.vary(&out));
}

test "a header that would add a line or take the place of ours is refused" {
    for ([_]Header{
        .{ .name = "", .value = "" },
        .{ .name = "a b", .value = "" },
        .{ .name = "a\r\nb", .value = "" },
        .{ .name = "a", .value = "b\r\nc: d" },
        .{ .name = "a", .value = "b\nc: d" },
        .{ .name = "a", .value = "\x00" },
        .{ .name = "HOST", .value = "x" },
        .{ .name = "Content-Length", .value = "1" },
        .{ .name = "Transfer-Encoding", .value = "chunked" },
        .{ .name = "connection", .value = "close" },
    }) |bad| try std.testing.expect(!isOwn(bad));
    try std.testing.expect(isOwn(.{ .name = "x-own_1", .value = "a\tb \xe9" }));
}
