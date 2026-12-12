//! Physical inline padding on a single preformatted row. It consumes inline
//! measure, but not its already measured one-line block strut.
const std = @import("std");

pub const Refusal = error{UnsupportedRowGeometry};
pub const Row = struct {
    inline_start_64: u32,
    inline_end_64: u32,
    block_64: u32,

    pub fn measured(strut: u32, left: u32, right: u32, top: u32, bottom: u32, relative: bool) Refusal!Row {
        if (strut == 0 or strut > 8192 or top != 0 or bottom != 0 or relative or left > 128 or right > 128)
            return error.UnsupportedRowGeometry;
        return .{ .block_64 = strut, .inline_start_64 = left * 64, .inline_end_64 = right * 64 };
    }

    pub fn available(row: Row, used_inline_64: u32) Refusal!u32 {
        const pad = row.inline_start_64 + row.inline_end_64;
        if (used_inline_64 < pad) return error.UnsupportedRowGeometry;
        return used_inline_64 - pad;
    }
};

test "start padding consumes inline measure without changing strut" {
    const t = std.testing;
    const row = try Row.measured(24 * 64, 20, 0, 0, 0, false);
    try t.expectEqual(@as(u32, 20 * 64), row.inline_start_64);
    try t.expectEqual(@as(u32, 24 * 64), row.block_64);
    for ([_]u32{ 610, 768, 20 }, [_]u32{ 590, 748, 0 }) |outer, inner|
        try t.expectEqual(inner * 64, try row.available(outer * 64));
    try t.expectError(error.UnsupportedRowGeometry, row.available(19 * 64));
}

test "inline end padding is retained; unknown axis and padding refused" {
    const t = std.testing;
    const row = try Row.measured(21 * 64, 4, 11, 0, 0, false);
    try t.expectEqual(@as(u32, 11 * 64), row.inline_end_64);
    try t.expectEqual(@as(u32, 21 * 64), row.block_64);
    try t.expectEqual(@as(u32, 33 * 64), try row.available(48 * 64));
    try t.expectError(error.UnsupportedRowGeometry, Row.measured(0, 0, 0, 0, 0, false));
    try t.expectError(error.UnsupportedRowGeometry, Row.measured(24 * 64, 0, 0, 1, 0, false));
    try t.expectError(error.UnsupportedRowGeometry, Row.measured(24 * 64, 0, 0, 0, 1, false));
    try t.expectError(error.UnsupportedRowGeometry, Row.measured(24 * 64, 0, 0, 0, 0, true));
    try t.expectError(error.UnsupportedRowGeometry, Row.measured(24 * 64, 129, 0, 0, 0, false));
}
