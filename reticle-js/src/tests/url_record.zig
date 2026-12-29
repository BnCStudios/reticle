//! Addresses and their parts as the URL Standard has them.

const std = @import("std");
const js = @import("../root.zig");

const record = js.url.record;
const testing = std.testing;
const Record = record.Record;

/// The address that `text` stands for on a page at `base`, or null.
fn resolved(arena: std.mem.Allocator, text: []const u8, base: ?[]const u8) !?Record {
    const from: ?Record = if (base) |address| try record.parse(arena, address, null) else null;
    return record.parse(arena, text, if (from) |*known| known else null) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => null,
    };
}

fn expectAddress(expected: ?[]const u8, text: []const u8, base: ?[]const u8) !void {
    errdefer std.debug.print("in <{s}> from <{s}>\n", .{ text, base orelse "" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = try resolved(arena.allocator(), text, base);
    if (expected) |address| {
        try testing.expectEqualStrings(address, try (found orelse return error.NoAddress).href(arena.allocator()));
        // What is shown stands for itself.
        try testing.expectEqualStrings(address, try (try record.parse(arena.allocator(), address, null)).href(arena.allocator()));
    } else if (found) |url| {
        std.debug.print("got <{s}>\n", .{try url.href(arena.allocator())});
        return error.AddressForNothing;
    }
}

test "an address of its own" {
    for ([_][2]?[]const u8{
        .{ "HTTP://EXAMPLE.com:80", "http://example.com/" },
        .{ "https:example.com/a", "https://example.com/a" },
        .{ "http:\\\\x:000090\\a\\..\\b", "http://x:90/b" },
        .{ " \x01http://exa\tmple.\ncom/\r ", "http://example.com/" },
        .{ "http://a/b/%2E%2e/c/./%2e", "http://a/c/" },
        .{ "http://a//b/..", "http://a//" },
        .{ "http://user:pa:ss@x@h/", "http://user:pa%3Ass%40x@h/" },
        .{ "http://:@h/", "http://h/" },
        .{ "http://:p@h/", "http://:p@h/" },
        .{ "http://h/ \"<>`{}^'?\"<>'`#\"<>`'", "http://h/%20%22%3C%3E%60%7B%7D%5E'?%22%3C%3E%27`#%22%3C%3E%60'" },
        .{ "foo://h/?'", "foo://h/?'" },
        .{ "http://h/%zz%", "http://h/%zz%" },
        .{ "http://h/\u{e9}?\u{e9}#\u{e9}", "http://h/%C3%A9?%C3%A9#%C3%A9" },
        .{ "http://h/\xED\xA0\x80", "http://h/%EF%BF%BD" },
        .{ "http://h?", "http://h/?" },
        .{ "http://h#", "http://h/#" },
        .{ "mailto:a b@c?d e", "mailto:a b@c?d%20e" },
        .{ "data:a  #b", "data:a %20#b" },
        .{ "foo:/a/../../b", "foo:/b" },
        .{ "foo:/.//p", "foo:/.//p" },
        .{ "foo:///p", "foo:///p" },
        .{ "foo://", "foo://" },
        .{ "foo://H%41 b", null },
        .{ "foo://H%41\u{e9}:80/", "foo://H%41%C3%A9:80/" },
        .{ "file:c|\\x", "file:///c:/x" },
        .{ "file://LOCALHOST/c:/../..", "file:///c:/" },
        .{ "file://h/x", "file://h/x" },
        .{ "file:///c:/a/../b", "file:///c:/b" },
        .{ "http://", null },
        .{ "http://h:65536", null },
        .{ "http://h:6x/", null },
        .{ "http://u@/", null },
        .{ "http://a b/", null },
        .{ "http://%zz/", null },
        .{ "/a", null },
        .{ "", null },
        .{ "1a:b", null },
        .{ "file://h:80/", null },
    }) |case| try expectAddress(case[1], case[0].?, null);
}

test "an address seen from a page" {
    const page = "http://u:p@h:81/a/b?q#f";
    for ([_][3]?[]const u8{
        .{ "", page, "http://u:p@h:81/a/b?q" },
        .{ "c", page, "http://u:p@h:81/a/c" },
        .{ "../../c/", page, "http://u:p@h:81/c/" },
        .{ "?r", page, "http://u:p@h:81/a/b?r" },
        .{ "#g", page, "http://u:p@h:81/a/b?q#g" },
        .{ "\\c", page, "http://u:p@h:81/c" },
        .{ "//o/x", page, "http://o/x" },
        .{ "http:c", page, "http://u:p@h:81/a/c" },
        .{ "https:c", page, "https://c/" },
        .{ "c:d", page, "c:d" },
        .{ "#g", "data:x?y", "data:x?y#g" },
        .{ "g", "data:x", null },
        .{ "", "about:blank", null },
        .{ "g", "foo:/a/b", "foo:/a/g" },
        .{ "\\g", "foo://h/a/b", "foo://h/a/\\g" },
        .{ "..", "file:///c:/a", "file:///c:/" },
        .{ "/x", "file:///c:/a", "file:///c:/x" },
        .{ "d:", "file:///c:/a", "d:" },
        .{ "d|/y", "file:///c:/a?q", "file:///d:/y" },
        .{ "?z", "file:///c:/a", "file:///c:/a?z" },
    }) |case| try expectAddress(case[2], case[0].?, case[1]);
}

test "hosts are written as computers know them" {
    for ([_][2]?[]const u8{
        .{ "0x7f.1", "127.0.0.1" },                                                       .{ "4294967295", "255.255.255.255" },                               .{ "010.0x.1.", "8.0.0.1" },
        .{ "1.2.3.4.5", null },                                                           .{ "256.1.1.1", null },                                             .{ "4294967296", null },
        .{ "1.2.3.09", null },                                                            .{ "1.2.3.x", "1.2.3.x" },                                          .{ "%31%2e2", "1.0.0.2" },
        .{ "[1:0:0:2:0:0:0:3]", "[1:0:0:2::3]" },                                         .{ "[::]", "[::]" },                                                .{ "[0:0:1:1:1:1:1:1]", "[::1:1:1:1:1:1]" },
        .{ "[1:0:2:3:4:5:6:7]", "[1:0:2:3:4:5:6:7]" },                                    .{ "[ABCD::1.2.3.4]", "[abcd::102:304]" },                          .{ "[1::]", "[1::]" },
        .{ "[1:2:3:4:5:6:7]", null },                                                     .{ "[1:2:3:4:5:6:7:8:9]", null },                                   .{ "[1::2::3]", null },
        .{ "[1:]", null },                                                                .{ "[:1]", null },                                                  .{ "[::1.2.3]", null },
        .{ "[::01.2.3.4]", null },                                                        .{ "[1:2:3:4:5:6::1.2.3.4]", null },                                .{ "[1:2:3:4:5::1.2.3.4]", "[1:2:3:4:5:0:102:304]" },
        .{ "[1:2:3:4:5:6:7::8]", null },                                                  .{ "[1:2:3:4:5:6:7::]", "[1:2:3:4:5:6:7:0]" },                      .{ "[1:2:3:4:5:6:7:1.2.3.4]", null },
        .{ "[12345::]", null },                                                           .{ "[::1", null },                                                  .{ "a%00", null },
        .{ "a%", null },
        // Outside of ASCII.
                                                                         .{ "Fa\u{df}.Ex", "xn--fa-hia.ex" },                                .{ "\u{5d0}\u{5d1}", "xn--4dbc" },
        .{ "\u{ff27}\u{ff4f}\u{3002}com", "go.com" },                                     .{ "%E4%BD%A0\u{597d}\u{4f60}\u{597d}", "xn--6qqa088eba" },         .{ "a\u{ad}b", "ab" },
        .{ "\u{ad}", null },                                                              .{ "xn--a", "xn--a" },                                              .{ "xn--a.\u{df}", null },
        .{ "xn--zca.\u{df}", "xn--zca.xn--zca" },                                         .{ "\u{2260}", "xn--1ch" },                                         .{ "=\u{338}", "xn--1ch" },
        .{ "\u{1e9e}", "xn--zca" },                                                       .{ "\u{3b2}\u{3cc}\u{3bb}\u{3bf}\u{3c2}.com", "xn--nxasmm1c.com" }, .{ "\u{4c0}", "xn--s5a" },
        .{ "a\u{2025}b", null },                                                          .{ "\u{200d}.a", null },                                            .{ "\u{dc1}\u{dca}\u{200d}\u{dbb}\u{dd3}", "xn--10cl1a0b660p" },
        .{ "\u{646}\u{627}\u{645}\u{647}\u{200c}\u{627}\u{6cc}", "xn--mgba3gch31f060k" }, .{ "\u{64a}a", null },                                              .{ "a\u{5be}b", null },
        .{ "\u{378}", null },                                                             .{ "\u{fffd}", null },                                              .{ "\u{301}a", null },
        .{ "a\u{202e}", null },                                                           .{ "GOO\u{3000}goo", null },                                        .{ "\u{ff05}\u{ff14}\u{ff11}", null },
        .{ "\u{ff10}\u{ff38}7f.1", "127.0.0.1" },                                         .{ "\u{1f4a9}.\u{1f525}", "xn--ls8h.xn--4v8h" },                    .{ "\xED\xA0\x80", null },
    }) |case| {
        errdefer std.debug.print("in {s}\n", .{case[0].?});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const found = try resolved(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "http://", case[0].?, "/" }), null);
        if (case[1]) |host| try testing.expectEqualStrings(host, (found orelse return error.NoAddress).host.?) else try testing.expectEqual(null, found);
    }
}

test "parts of an address and their changes" {
    const whole = "https://u:p@h:81/a/b?q#f";
    for ([_]struct { []const u8, record.Part, []const u8, []const u8 }{
        .{ whole, .protocol, "http", "http://u:p@h:81/a/b?q#f" },
        .{ whole, .protocol, "WS:rest", "ws://u:p@h:81/a/b?q#f" },
        .{ whole, .protocol, "foo", whole },
        .{ whole, .protocol, "file", whole },
        .{ whole, .protocol, "\u{e9}", whole },
        .{ whole, .protocol, "", whole },
        .{ "http://h:443/", .protocol, "https", "https://h/" },
        .{ "foo://h/", .protocol, "bar", "bar://h/" },
        .{ "foo://h/", .protocol, "http", "foo://h/" },
        .{ "file:///a", .protocol, "http", "file:///a" },
        .{ whole, .username, "a:b", "https://a%3Ab:p@h:81/a/b?q#f" },
        .{ whole, .password, "", "https://u@h:81/a/b?q#f" },
        .{ "file:///a", .username, "x", "file:///a" },
        .{ "mailto:a", .password, "x", "mailto:a" },
        .{ whole, .host, "x:82/y", "https://u:p@x:82/a/b?q#f" },
        .{ whole, .host, "x", "https://u:p@x:81/a/b?q#f" },
        .{ whole, .host, "x:", "https://u:p@x:81/a/b?q#f" },
        .{ whole, .host, "x:65536", "https://u:p@x:81/a/b?q#f" },
        .{ whole, .host, "x:443", "https://u:p@x/a/b?q#f" },
        .{ whole, .host, "", whole },
        .{ whole, .host, "a b", whole },
        .{ whole, .hostname, "x:82", whole },
        .{ whole, .hostname, "[::1]?", "https://u:p@[::1]:81/a/b?q#f" },
        .{ "foo://h/p", .hostname, "", "foo:///p" },
        .{ "foo://h:1/p", .hostname, "", "foo://h:1/p" },
        .{ "file:///p", .host, "x", "file://x/p" },
        .{ "file://x/p", .host, "localhost", "file:///p" },
        .{ "file:///p", .host, "x:1", "file:///p" },
        .{ "mailto:a", .host, "x", "mailto:a" },
        .{ whole, .port, "90x", "https://u:p@h:90/a/b?q#f" },
        .{ whole, .port, "", "https://u:p@h/a/b?q#f" },
        .{ whole, .port, "443", "https://u:p@h/a/b?q#f" },
        .{ whole, .port, "x", whole },
        .{ whole, .port, "65536", whole },
        .{ "file:///a", .port, "1", "file:///a" },
        .{ whole, .pathname, "x/../y?#", "https://u:p@h:81/y%3F%23?q#f" },
        .{ whole, .pathname, "", "https://u:p@h:81/?q#f" },
        .{ whole, .pathname, "\\x", "https://u:p@h:81/x?q#f" },
        .{ "foo://h/a", .pathname, "", "foo://h" },
        .{ "foo:/a", .pathname, "//b", "foo:/.//b" },
        .{ "mailto:a", .pathname, "x", "mailto:a" },
        .{ whole, .search, "?a b'#", "https://u:p@h:81/a/b?a%20b%27%23#f" },
        .{ whole, .search, "", "https://u:p@h:81/a/b#f" },
        .{ whole, .search, "??", "https://u:p@h:81/a/b??#f" },
        .{ whole, .hash, "a\tb`", "https://u:p@h:81/a/b?q#ab%60" },
        .{ whole, .hash, "#", "https://u:p@h:81/a/b?q#" },
        .{ whole, .hash, "", "https://u:p@h:81/a/b?q" },
        .{ "javascript:x", .hash, "y", "javascript:x#y" },
    }) |case| {
        errdefer std.debug.print("in <{s}>.{s} = <{s}>\n", .{ case[0], @tagName(case[1]), case[2] });
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var url = try record.parse(arena.allocator(), case[0], null);
        try url.set(arena.allocator(), case[1], case[2]);
        try testing.expectEqualStrings(case[3], try url.href(arena.allocator()));
    }

    for ([_]struct { []const u8, []const u8, []const []const u8 }{
        .{ whole, "https://h:81", &.{ "https:", "u", "p", "h:81", "h", "81", "/a/b", "?q", "#f" } },
        .{ "http://h/?#", "http://h", &.{ "http:", "", "", "h", "h", "", "/", "", "" } },
        .{ "mailto:a", "null", &.{ "mailto:", "", "", "", "", "", "a", "", "" } },
        .{ "file://h/a", "file://", &.{ "file:", "", "", "h", "h", "", "/a", "", "" } },
        .{ "foo://h/a", "null", &.{ "foo:", "", "", "h", "h", "", "/a", "", "" } },
        .{ "blob:https://h:443/x", "https://h", &.{ "blob:", "", "", "", "", "", "https://h:443/x", "", "" } },
        .{ "blob:ftp://h/x", "null", &.{ "blob:", "", "", "", "", "", "ftp://h/x", "", "" } },
        .{ "blob:blob:https://h/", "null", &.{ "blob:", "", "", "", "", "", "blob:https://h/", "", "" } },
    }) |case| {
        errdefer std.debug.print("in <{s}>\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const url = try record.parse(arena.allocator(), case[0], null);
        try testing.expectEqualStrings(case[1], try url.origin(arena.allocator()));
        for (std.enums.values(record.Part), case[2]) |part, expected| try testing.expectEqualStrings(expected, try url.get(arena.allocator(), part));
    }
}

/// Parses and changes an address that `random` puts together from pieces that mean something.
fn tryPieces(random: std.Random) !void {
    const pieces = [_][]const u8{
        "http", "https", "file",  "foo", "blob", ":",    ":", "/",    "/",      "//",       "\\",     "?",       "#",        "@",            "[",         "]", "::", ".", "..", "%2e", "%", "%41", "c:", "c|", "1",
        "0x",   "256",   "65536", " ",   "\t",   "\x00", "a", "xn--", "\u{e9}", "\u{ff0e}", "\u{ad}", "\u{5d0}", "\u{200d}", "\xED\xA0\x80", "localhost", "'", "|",  "^",
    };
    var buf: [2][400]u8 = undefined;
    var texts: [2][]const u8 = undefined;
    for (&buf, &texts) |*own, *text| {
        var out: std.Io.Writer = .fixed(own);
        for (0..random.uintLessThan(usize, 14)) |_| try out.writeAll(pieces[random.uintLessThan(usize, pieces.len)]);
        text.* = out.buffered();
    }
    errdefer std.debug.print("in {f} and {f}\n", .{ std.ascii.hexEscape(texts[0], .lower), std.ascii.hexEscape(texts[1], .lower) });
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const base = try record.parse(arena, "http://u@h:81/a/b?q", null);
    var url = record.parse(arena, texts[0], &base) catch |err| return if (err == error.InvalidUrl) {} else err;
    for (0..std.enums.values(record.Part).len + 1) |i| {
        const was_file = std.mem.eql(u8, url.scheme, "file");
        if (i > 0) try url.set(arena, @fromBackingInt(@intCast(i - 1)), texts[1]);
        // The standard does not look again at the host and the path that a file gets this way.
        if (!was_file and std.mem.eql(u8, url.scheme, "file")) return;
        const shown = try url.href(arena);
        for (shown) |c| try testing.expect(c >= 0x20 and c < 0x7F);
        const again = record.parse(arena, shown, null) catch return error.ShownIsNoAddress;
        try testing.expectEqualStrings(shown, try again.href(arena));
        try testing.expectEqualStrings(try url.origin(arena), try again.origin(arena));
    }
}

test "what is shown of any address stands for the same one" {
    var prng: std.Random.DefaultPrng = .init(37);
    for (0..20_000) |_| try tryPieces(prng.random());
}

test "an address that runs out of memory leaves nothing" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var arena: std.heap.ArenaAllocator = .init(allocator);
            defer arena.deinit();
            var url = try record.parse(arena.allocator(), "http://u:p@b\u{fc}cher.de:81/a/../\u{e9}?q'#f`", null);
            try url.set(arena.allocator(), .host, "x:1");
            try testing.expectEqualStrings("http://u:p@x:1/%C3%A9?q%27#f%60", try url.href(arena.allocator()));
        }
    }.run, .{});
}

test "a long address takes time in proportion" {
    const count = 200_000;
    for ([_][2][]const u8{ .{ "http://h/", "a/" }, .{ "http://h/", "../" }, .{ "http://", "@" }, .{ "http://", "1." }, .{ "http://", "\u{e9}" }, .{ "data:", " " }, .{ "http://h/?", "\u{e9}" } }) |case| {
        var text: std.ArrayListUnmanaged(u8) = .empty;
        defer text.deinit(testing.allocator);
        try text.appendSlice(testing.allocator, case[0]);
        for (0..count) |_| try text.appendSlice(testing.allocator, case[1]);
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        _ = record.parse(arena.allocator(), text.items, null) catch |err| try testing.expectEqual(error.InvalidUrl, err);
    }
    const huge = try testing.allocator.alloc(u8, record.max_bytes + 1);
    defer testing.allocator.free(huge);
    @memset(huge, 'a');
    try testing.expectError(error.InvalidUrl, record.parse(testing.allocator, huge, null));
}
