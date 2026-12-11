const std = @import("std");
const native = @import("html_bytes.zig");
const vectors = @embedFile("byte-vectors.bin");

test "whole-string replace and fatal results across every one/two-byte and EUC auxiliary prefix" {
    const a = std.testing.allocator;
    var at: usize = 0;
    var count: [2]usize = @splat(0);
    var replace_diff: [2]usize = @splat(0);
    var fatal_diff: [2]usize = @splat(0);
    while (at < vectors.len) {
        if (at + 4 > vectors.len) return error.MalformedReference;
        const mode = vectors[at];
        const len = vectors[at + 1];
        const out_len = vectors[at + 2];
        const strict_should_pass = vectors[at + 3] == 1;
        at += 4;
        if (mode > 1 or len > 3 or out_len > 9 or at + len + out_len > vectors.len)
            return error.MalformedReference;
        const source = vectors[at..][0..len];
        const expected = vectors[at + len ..][0..out_len];
        at += @as(usize, len) + out_len;
        const encoding: native.Encoding = if (mode == 0) .shift_jis else .@"euc-jp";
        count[mode] += 1;
        const actual = try native.decode(a, source, encoding, false, .replace, 64);
        defer if (actual.len != 0) a.free(actual);
        if (!std.mem.eql(u8, actual, expected)) {
            replace_diff[mode] += 1;
            if (replace_diff[mode] <= 20) std.debug.print("replace {s} {x}: native {x}, reference {x}\n", .{ @tagName(encoding), source, actual, expected });
        }
        const fatal = native.decode(a, source, encoding, false, .fatal, 64);
        const strict = if (fatal) |ok| blk: {
            defer if (ok.len != 0) a.free(ok);
            if (!std.mem.eql(u8, ok, expected)) break :blk false;
            break :blk true;
        } else |err| blk: {
            if (err != error.InvalidEncoding) return err;
            break :blk false;
        };
        if (strict != strict_should_pass) {
            fatal_diff[mode] += 1;
            if (fatal_diff[mode] <= 15) std.debug.print("fatal {s} {x}: native {}, reference {}\n", .{ @tagName(encoding), source, strict, strict_should_pass });
        }
    }
    std.debug.print("reference vectors: {any}; replacement differences {any}; fatal differences {any}\n", .{ count, replace_diff, fatal_diff });
    try std.testing.expectEqual([2]usize{ 65793, 131329 }, count);
    try std.testing.expectEqual([2]usize{ 0, 0 }, replace_diff);
    try std.testing.expectEqual([2]usize{ 0, 0 }, fatal_diff);
}
