const std = @import("std");
const native = @import("html_bytes.zig");

test "Big5 conformance against the pinned WPT reference helper" {
    try verify("wpt-vectors.bin", .{ 0, 0 }, .{ 0, 0 });
}

test "Big5 pinned Chromium comparison discloses disagreements" {
    // Chromium differs on four normative two-code-point mappings and
    // their continuations. The independent WPT replay above is exact.
    try verify("legacy-vectors.bin", .{ 4, 1028 }, .{ 4, 516 });
}

fn verify(path: []const u8, expected_replace: [2]usize, expected_fatal: [2]usize) !void {
    const a = std.testing.allocator;
    const vectors = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, a, .limited(2 * 1024 * 1024));
    defer a.free(vectors);
    var at: usize = 0;
    var count: [2]usize = @splat(0);
    var replace_diff: [2]usize = @splat(0);
    var fatal_diff: [2]usize = @splat(0);
    while (at < vectors.len) {
        if (at + 4 > vectors.len) return error.MalformedReference;
        const mode = vectors[at];
        const len = vectors[at + 1];
        const out_len = vectors[at + 2];
        const should_pass = vectors[at + 3] == 1;
        at += 4;
        if (mode >= count.len or len > 3 or out_len > 9 or at + len + out_len > vectors.len)
            return error.MalformedReference;
        const source = vectors[at..][0..len];
        const expected = vectors[at + len ..][0..out_len];
        at += @as(usize, len) + out_len;
        const encoding: native.Encoding = .big5;
        count[mode] += 1;
        const actual = try native.decode(a, source, encoding, false, .replace, 64);
        defer if (actual.len != 0) a.free(actual);
        if (!std.mem.eql(u8, actual, expected)) {
            replace_diff[mode] += 1;
            if (replace_diff[mode] <= 4) std.debug.print("Big5 divergence {d} {x} {x} {x}\n", .{ mode, source, actual, expected });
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

    try std.testing.expectEqual([2]usize{ 65793, 65793 }, count);
    try std.testing.expectEqual(expected_replace, replace_diff);
    try std.testing.expectEqual(expected_fatal, fatal_diff);
}
