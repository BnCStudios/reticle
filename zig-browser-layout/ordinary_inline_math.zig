//! Ordinary horizontal layout consumes a CSS length+percentage against its
//! actual containing inline size. A missing basis is not an intrinsic zero.
const std = @import("std");

pub const Term = struct {
    px: f64,
    percent: f64,

    pub fn used(self: Term, definite_inline: ?u32, bound: u32, clamp_nonnegative: bool) error{UnsupportedOrdinaryInlineMath}!i32 {
        const inline_size = definite_inline orelse return error.UnsupportedOrdinaryInlineMath;
        const resolved = self.px + self.percent / 100 * @as(f64, @floatFromInt(inline_size));
        const value = if (clamp_nonnegative) @max(0, resolved) else resolved;
        const integral = @round(value);
        // The current ordinary model contains integral physical edge data.
        // Do not turn a true nonintegral result into an integral fake.
        if (!std.math.isFinite(resolved) or @abs(value - integral) > 1e-9 or
            @abs(integral) > @as(f64, @floatFromInt(@min(bound, std.math.maxInt(i32)))))
            return error.UnsupportedOrdinaryInlineMath;
        return @intFromFloat(integral);
    }
};

pub const DefiniteFlex = @import("flex_definite_inline.zig");

pub const Recipe = struct {
    definite_flex: ?DefiniteFlex.Recipe = null,
    width: ?Term = null,
    minimum: ?Term = null,
    maximum: ?Term = null,
    margin: [4]?Term = @splat(null),
    padding: [4]?Term = @splat(null),
};

test "only a real containing width resolves mixed signed CSS edges" {
    const t: Term = .{ .px = -3, .percent = 50 };
    try std.testing.expectEqual(@as(i32, 247), try t.used(500, 4096, true));
    try std.testing.expectEqual(@as(i32, 0), try t.used(2, 4096, true));
    try std.testing.expectEqual(@as(i32, -2), try t.used(2, 4096, false));
    try std.testing.expectError(error.UnsupportedOrdinaryInlineMath, t.used(501, 4096, true));
    try std.testing.expectError(error.UnsupportedOrdinaryInlineMath, t.used(null, 4096, true));
    try std.testing.expectError(error.UnsupportedOrdinaryInlineMath, (Term{ .px = 50, .percent = 0 }).used(null, 4096, true));
}
