//! Conservative rectangular support for an authored unblurred centered
//! exterior ring under a real containing clip. A positive intersection
//! is a paint obligation, never a claim that a rounded ring was rasterized.
const std = @import("std");

pub const Rect = struct { l: i64, t: i64, r: i64, b: i64 };
pub const Error = error{UnprovedClippedExteriorRing};

fn valid(b: Rect) bool {
    return b.r > b.l and b.b > b.t and
        @max(@abs(b.l), @abs(b.t), @abs(b.r), @abs(b.b)) <= 1 << 30;
}

pub fn support(caster: Rect, clip: Rect, spread_px: u32, color_alpha: u8) Error!?Rect {
    if (!valid(caster) or !valid(clip) or spread_px == 0 or spread_px > 64 or color_alpha == 0)
        return error.UnprovedClippedExteriorRing;
    const s: i64 = @as(i64, spread_px) * 64;
    const ink: Rect = .{
        .l = @max(clip.l, caster.l - s),
        .t = @max(clip.t, caster.t - s),
        .r = @min(clip.r, caster.r + s),
        .b = @min(clip.b, caster.b + s),
    };
    return if (valid(ink)) ink else null;
}

pub fn intersects(physical: Rect, viewport: Rect) Error!bool {
    if (!valid(physical) or !valid(viewport)) return error.UnprovedClippedExteriorRing;
    return physical.l < viewport.r and physical.r > viewport.l and physical.t < viewport.b and physical.b > viewport.t;
}

test "clip exact extent without changing actual translated ring paint duty" {
    const clip = Rect{ .l = 41600, .t = 206768, .r = 79360, .b = 237488 };
    const bar = Rect{ .l = clip.l, .t = clip.t, .r = clip.r, .b = clip.t + 56 * 64 };
    const held = (try support(bar, clip, 1, 26)).?;
    try std.testing.expectEqual(Rect{ .l = clip.l, .t = clip.t, .r = clip.r, .b = bar.b + 64 }, held);
    try std.testing.expect(!try intersects(held, .{ .l = 0, .t = 0, .r = 81920, .b = 51200 }));
    try std.testing.expect(try intersects(held, .{ .l = 0, .t = clip.t, .r = 81920, .b = clip.t + 51200 }));
    try std.testing.expectError(error.UnprovedClippedExteriorRing, support(bar, clip, 1, 0));
}
