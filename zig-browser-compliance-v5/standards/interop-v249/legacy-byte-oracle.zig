const std = @import("std");
const native = @import("html_bytes.zig");

test "Korean complete byte pairs and Japanese designation and graphic-state matrix" {
    const a = std.testing.allocator;
    const vectors = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "legacy-vectors.bin", a, .limited(8 * 1024 * 1024));
    defer a.free(vectors);
    var at: usize = 0;
    var count: [8]usize = @splat(0);
    var replace_diff: [8]usize = @splat(0);
    var fatal_diff: [8]usize = @splat(0);
    while (at < vectors.len) {
        if (at + 4 > vectors.len) return error.MalformedReference;
        const mode = vectors[at];
        const len = vectors[at + 1];
        const out_len = vectors[at + 2];
        const should_pass = vectors[at + 3] == 1;
        at += 4;
        if (mode >= count.len or len > 9 or out_len > 24 or at + len + out_len > vectors.len)
            return error.MalformedReference;
        const source = vectors[at..][0..len];
        const expected = vectors[at + len ..][0..out_len];
        at += @as(usize, len) + out_len;
        const encoding: native.Encoding = if (mode == 0) .@"euc-kr" else .@"iso-2022-jp";
        count[mode] += 1;
        const actual = try native.decode(a, source, encoding, false, .replace, 64);
        defer if (actual.len != 0) a.free(actual);
        if (!std.mem.eql(u8, actual, expected)) {
            replace_diff[mode] += 1;
            std.debug.print("DESIGNATION-DIFF {d} {x} {x} {x}\n", .{ mode, source, actual, expected });
        }
        if (native.decode(a, source, encoding, false, .fatal, 64)) |decoded| {
            defer if (decoded.len != 0) a.free(decoded);
            if (!should_pass or !std.mem.eql(u8, decoded, expected)) {
                fatal_diff[mode] += 1;
                if (fatal_diff[mode] <= 4) std.debug.print("cohort {d} fatal accepted {x}, reference {any}\n", .{ mode, source, should_pass });
            }
        } else |err| {
            if (err != error.InvalidEncoding) return err;
            if (should_pass) {
                fatal_diff[mode] += 1;
                if (fatal_diff[mode] <= 4) std.debug.print("cohort {d} fatal rejected {x}\n", .{ mode, source });
            }
        }
    }
    std.debug.print("cohort sizes {any}; replacement differences {any}; fatal differences {any}\n", .{ count, replace_diff, fatal_diff });
    try std.testing.expectEqual([8]usize{ 65793, 65818, 65793, 65793, 65793, 65793, 65793, 65793 }, count);
    // Independently verify every reported value with the pinned WPT
    // reference helper in verify-iso-designations.py. Native follows the
    // standard restore-to-queue steps, not Chromium's malformed cases.
    try std.testing.expectEqual([8]usize{ 0, 0, 0, 2, 2, 260, 2, 260 }, replace_diff);
    try std.testing.expectEqual(@as([8]usize, @splat(0)), fatal_diff);
}
