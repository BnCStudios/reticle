//! Replay of separately pinned Chromium's recording of unchanged WPT inputs.
const std = @import("std");
const html = @import("html_bytes.zig");
const sc = @import("gb18030.zig");

const Recorded = struct {
    label: []const u8,
    input: []u8,
    full_output: []const u8,
    name: []const u8,
    expected: []const u8,
    chromium_result: []const u8,
    chromium_pass: bool,
};

test "live native HTML decoder matches all 632 observed original source WPT assertions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var total: usize = 0;
    for ([_][]const u8{ @embedFile("reference/gb18030-original.json"), @embedFile("reference/gbk-original.json") }) |file| {
        const original = try std.json.parseFromSliceLeaky([]Recorded, a, file, .{});
        for (original) |r| {
            const encoding = html.resolveLabel(r.label) orelse return error.MissingDecoderLabel;
            const actual = try html.decode(a, r.input, encoding, false, .replace, 64);
            if (!r.chromium_pass or !std.mem.eql(u8, r.expected, actual) or !std.mem.eql(u8, r.full_output, actual)) {
                std.debug.print("Mismatch {s} / {s}, bytes {any}, expected {any}, Chromium {any}, native {any}\n",
                    .{ r.name, r.label, r.input, r.expected, r.full_output, actual });
                return error.DecoderOracleMismatch;
            }
            total += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 632), total);
}

test "dense native two-byte cursor matches all 23940 exact scalar results in pinned Chromium both labels" {
    const oracle_a = @embedFile("reference/gb18030-pairs.u32");
    const oracle_b = @embedFile("reference/gbk-pairs.u32");
    try std.testing.expectEqualSlices(u8, oracle_a, oracle_b);
    for (0..23940) |p| {
        const col = p % 190;
        const bytes: [2]u8 = .{ @intCast(p / 190 + 0x81), @intCast(col + @as(usize, if (col < 63) 0x40 else 0x41)) };
        var cursor: sc.Cursor = .{};
        const cp = cursor.next(&bytes) orelse return error.NoPair;
        try std.testing.expect(cp == .scalar);
        try std.testing.expectEqual(std.mem.readInt(u32, oracle_a[p*4..][0..4], .little), @as(u32, cp.scalar));
        try std.testing.expect(cursor.next(&bytes) == null);
    }
}

test "real HTML document transport and meta aliases use bounded GB decoder; invalid policy is unchanged" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const body = "<p>\xd6\xd0\xce\xc4\x90\x30\x81\x30</p>";
    const expected = "<p>中文\u{10000}</p>";
    const header = try html.decodeDocument(a,body,.{.transport_label="GB2312"});
    try std.testing.expectEqual(html.Encoding.gbk,header.encoding);
    try std.testing.expectEqual(html.Provenance.transport,header.provenance);
    try std.testing.expectEqualStrings(expected,header.utf8);
    const doc = try html.decodeDocument(a,"<meta charset=gb18030>"++body,.{});
    try std.testing.expectEqual(html.Encoding.gb18030,doc.encoding);
    try std.testing.expectEqual(html.Provenance.meta_prescan,doc.provenance);
    try std.testing.expectEqualStrings("<meta charset=gb18030>"++expected,doc.utf8);
    try std.testing.expectError(error.DecodedInputTooLarge,html.decodeDocument(a,body,.{.transport_label="GBK",.max_decoded_bytes=9}));
    try std.testing.expectError(error.InvalidEncoding,html.decode(a,"\x81\x30",.gbk,false,.fatal,32));
}
