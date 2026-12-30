//! What a downloaded file is called. The server and the page only suggest it: what comes out is one name
//! without a folder that every system takes.

const std = @import("std");
const content = @import("content.zig");

const Allocator = std.mem.Allocator;

/// What `Content-Disposition` says: RFC 6266.
pub const Disposition = struct {
    is_attachment: bool = false,
    /// Not safe as it is.
    name: ?[]const u8 = null,

    pub fn parse(arena: Allocator, value: []const u8) Allocator.Error!Disposition {
        const end = std.mem.indexOfScalar(u8, value, ';') orelse value.len;
        const kind = std.mem.trim(u8, value[0..end], " \t");
        var out: Disposition = .{ .is_attachment = kind.len > 0 and !std.ascii.eqlIgnoreCase(kind, "inline") and std.mem.indexOfScalar(u8, kind, '=') == null };
        var is_extended = false;
        var at = if (std.mem.indexOfScalar(u8, kind, '=') != null) 0 else end;
        while (at < value.len) {
            at = std.mem.indexOfNonePos(u8, value, at, "; \t") orelse break;
            const equals = std.mem.indexOfAnyPos(u8, value, at, "=;") orelse break;
            if (value[equals] == ';') {
                at = equals;
                continue;
            }
            const name = std.mem.trim(u8, value[at..equals], " \t");
            at = std.mem.indexOfNonePos(u8, value, equals + 1, " \t") orelse value.len;
            const text = try parameter(arena, value, &at);
            if (std.ascii.eqlIgnoreCase(name, "filename*")) {
                out.name = try extended(arena, text) orelse continue;
                is_extended = true;
            } else if (std.ascii.eqlIgnoreCase(name, "filename") and !is_extended and out.name == null) out.name = try unescape(arena, text);
        }
        return out;
    }

    fn parameter(arena: Allocator, value: []const u8, at: *usize) ![]const u8 {
        if (at.* == value.len or value[at.*] != '"') {
            const start = at.*;
            at.* = std.mem.indexOfScalarPos(u8, value, start, ';') orelse value.len;
            return std.mem.trim(u8, value[start..at.*], " \t");
        }
        var out: std.ArrayList(u8) = .empty;
        at.* += 1;
        while (at.* < value.len and value[at.*] != '"') : (at.* += 1) {
            if (value[at.*] == '\\' and at.* + 1 < value.len) at.* += 1;
            try out.append(arena, value[at.*]);
        }
        at.* = std.mem.indexOfScalarPos(u8, value, at.*, ';') orelse value.len;
        return out.items;
    }

    /// `charset'language'escaped`
    fn extended(arena: Allocator, text: []const u8) !?[]const u8 {
        const first = std.mem.indexOfScalar(u8, text, '\'') orelse return null;
        const second = std.mem.indexOfScalarPos(u8, text, first + 1, '\'') orelse return null;
        const bytes = try unescape(arena, text[second + 1 ..]);
        if (std.ascii.eqlIgnoreCase(text[0..first], "utf-8")) return if (std.unicode.utf8ValidateSlice(bytes)) bytes else null;
        if (!std.ascii.eqlIgnoreCase(text[0..first], "iso-8859-1")) return null;
        var out: std.ArrayList(u8) = .empty;
        for (bytes) |byte| try out.print(arena, "{u}", .{byte});
        return out.items;
    }
};

fn unescape(arena: Allocator, text: []const u8) ![]u8 {
    return std.Uri.percentDecodeInPlace(try arena.dupe(u8, text));
}

const max_bytes = 200;

/// `said` by the server or the page, else what the address and the type of the content give.
pub fn suggest(arena: Allocator, said: ?[]const u8, url: []const u8, content_type: ?[]const u8) Allocator.Error![]const u8 {
    if (said) |text| if (try safe(arena, text)) |name| return name;
    if (try ofUrl(arena, url)) |name| return name;
    var buf: [128]u8 = undefined;
    return std.mem.concat(arena, u8, &.{ "download", extensionOf(content.Type.parse(content_type orelse "", &buf).essence) });
}

/// The last part of the path.
fn ofUrl(arena: Allocator, url: []const u8) !?[]const u8 {
    const start = (std.mem.indexOf(u8, url, "://") orelse return null) + 3;
    const end = std.mem.indexOfAnyPos(u8, url, start, "?#") orelse url.len;
    const slash = std.mem.lastIndexOfScalar(u8, url[start..end], '/') orelse return null;
    return safe(arena, try unescape(arena, url[start + slash + 1 .. end]));
}

fn extensionOf(essence: []const u8) []const u8 {
    for ([_][2][]const u8{
        .{ "text/plain", ".txt" },      .{ "text/html", ".html" },      .{ "text/css", ".css" },
        .{ "text/csv", ".csv" },        .{ "text/javascript", ".js" },  .{ "application/json", ".json" },
        .{ "application/pdf", ".pdf" }, .{ "application/xml", ".xml" }, .{ "application/zip", ".zip" },
        .{ "image/png", ".png" },       .{ "image/jpeg", ".jpg" },      .{ "image/gif", ".gif" },
        .{ "image/svg+xml", ".svg" },   .{ "image/webp", ".webp" },
    }) |pair| if (std.mem.eql(u8, pair[0], essence)) return pair[1];
    return "";
}

/// `text` as the name of a file. Null when nothing of it is left.
fn safe(arena: Allocator, text: []const u8) !?[]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var rest = text;
    while (rest.len > 0) {
        const len = std.unicode.utf8ByteSequenceLength(rest[0]) catch rest.len + 1;
        const point = if (len <= rest.len) std.unicode.utf8Decode(rest[0..len]) catch null else null;
        const taken: usize = if (point == null) 1 else len;
        defer rest = rest[taken..];
        const known = point orelse {
            try out.append(arena, '_');
            continue;
        };
        switch (known) {
            0...0x1f, 0x7f...0x9f, '/', '\\', ':', '*', '?', '"', '<', '>', '|' => try out.append(arena, '_'),
            // They would show a name in another order than it has.
            0x200e, 0x200f, 0x202a...0x202e, 0x2066...0x2069, 0xfeff => {},
            else => try out.appendSlice(arena, rest[0..taken]),
        }
    }
    // Hidden on some systems, and dropped at the end by others.
    const name = std.mem.trimEnd(u8, std.mem.trimStart(u8, out.items, ". "), ". ");
    if (name.len == 0) return null;
    const short = try shorten(arena, name);
    const extension = split(short)[1];
    const dangerous = std.ascii.eqlIgnoreCase(short, "desktop.ini") or std.ascii.eqlIgnoreCase(extension, ".lnk") or
        std.ascii.eqlIgnoreCase(extension, ".url") or std.ascii.eqlIgnoreCase(extension, ".scf");
    const stem = name[0 .. std.mem.indexOfScalar(u8, name, '.') orelse name.len];
    const device = isDevice(std.mem.trim(u8, stem, " "));
    if (!device and !dangerous) return short;
    return try shorten(arena, try std.mem.concat(arena, u8, &.{ if (device) "_" else "", short, if (dangerous) ".download" else "" }));
}

/// Names that stand for devices on Windows, with any extension.
fn isDevice(stem: []const u8) bool {
    for ([_][]const u8{ "con", "prn", "aux", "nul", "conin$", "conout$", "clock$" }) |name| if (std.ascii.eqlIgnoreCase(stem, name)) return true;
    if (stem.len != 4 or stem[3] < '0' or stem[3] > '9') return false;
    return std.ascii.eqlIgnoreCase(stem[0..3], "com") or std.ascii.eqlIgnoreCase(stem[0..3], "lpt");
}

fn shorten(arena: Allocator, name: []const u8) ![]const u8 {
    if (name.len <= max_bytes) return name;
    const parts = split(name);
    const extension = if (parts[1].len <= 32) parts[1] else "";
    var len = max_bytes - extension.len;
    while (name[len] & 0xc0 == 0x80) len -= 1;
    return std.mem.concat(arena, u8, &.{ std.mem.trimEnd(u8, name[0..len], ". "), extension });
}

/// The name before its extension, and the extension with its dot.
pub fn split(name: []const u8) [2][]const u8 {
    const dot = std.mem.lastIndexOfScalar(u8, name, '.') orelse name.len;
    return .{ name[0..dot], name[dot..] };
}

test "what a server says of a file" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    for ([_]struct { []const u8, bool, ?[]const u8 }{
        .{ "attachment", true, null },
        .{ "inline; filename=a.txt", false, "a.txt" },
        .{ "ATTACHMENT; filename=\"a;\\\"b.txt\"; x=y", true, "a;\"b.txt" },
        .{ "attachment; filename=plain.txt; filename*=UTF-8''h%C3%A9llo.txt", true, "héllo.txt" },
        .{ "attachment; filename*=iso-8859-1'en'%e4.txt; filename=plain.txt", true, "ä.txt" },
        .{ "attachment; filename*=UTF-8''%ff; filename=b", true, "b" },
        .{ "filename=c", false, "c" },
        .{ "attachment; ; filename", true, null },
        .{ "attachment; filename=\"open", true, "open" },
        .{ "attachment; filename=", true, "" },
        .{ "", false, null },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const found: Disposition = try .parse(state.allocator(), case[0]);
        try std.testing.expectEqual(case[1], found.is_attachment);
        try std.testing.expectEqual(case[2] == null, found.name == null);
        if (case[2]) |name| try std.testing.expectEqualStrings(name, found.name.?);
    }
}

test "no name leaves the folder" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const many_x: [150]u8 = @splat('x');
    const many_e: [200]u8 = @bitCast(@as([100][2]u8, @splat("é".*)));
    for ([_]struct { ?[]const u8, []const u8, ?[]const u8, []const u8 }{
        .{ "../../etc/passwd", "", null, "_.._etc_passwd" },
        .{ "..", "https://a.b/..%2f..%5cc.txt?d/e", null, "_.._c.txt" },
        .{ "C:\\a\x00\n.txt", "", null, "C__a__.txt" },
        .{ ".bashrc", "", null, "bashrc" },
        .{ "desktop.INI", "", null, "desktop.INI.download" },
        .{ "readme.LnK. ", "", null, "readme.LnK.download" },
        .{ null, "https://a.b/doc%2eurl", null, "doc.url.download" },
        .{ "image.scf", "", null, "image.scf.download" },
        .{ "nul.txt", "", null, "_nul.txt" },
        .{ "COM1", "", null, "_COM1" },
        .{ "a. . ", "", null, "a" },
        .{ "exe\u{202e}txt.a\xff", "", null, "exetxt.a_" },
        .{ null, "https://a.b/", "text/plain; charset=x", "download.txt" },
        .{ "", "data:x", "a/b", "download" },
        .{ many_x ++ many_x ++ ".url", "", null, many_x ++ many_x[0..41] ++ ".download" },
        .{ many_x ++ many_x ++ ".html", "", null, many_x ++ many_x[0..45] ++ ".html" },
        .{ "a" ++ many_e ++ many_e, "", null, "a" ++ many_e[0 .. 99 * 2] },
    }) |case| try std.testing.expectEqualStrings(case[3], try suggest(arena, case[0], case[1], case[2]));
}
