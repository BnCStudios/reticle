//! Conservative visibility bound for the supported black exterior pair.
//! An offscreen ink result is not a subtree skip: the source/geometry and
//! both effects stay live, and every new scroll/placement reruns the test.
const std = @import("std");
pub const Rect = struct { l: i64, t: i64, r: i64, b: i64 };
pub const Layer = struct { x: i32, y: i32, blur: u32, spread: i32 };
pub const Error = error{UnprovedExteriorPairPaint};
const unit: i64 = 64;

fn rect(v: Rect) bool {
    return v.l < v.r and v.t < v.b and @abs(v.l) <= 64 * 65536 and @abs(v.r) <= 64 * 65536 and
        @abs(v.t) <= 64 * 65536 and @abs(v.b) <= 64 * 65536;
}
fn overlaps(a: Rect, b: Rect) bool {
    return a.l < b.r and b.l < a.r and a.t < b.b and b.t < a.b;
}

pub fn support(caster: Rect, layers: [2]Layer) Error!Rect {
    if (!rect(caster)) return error.UnprovedExteriorPairPaint;
    var ink = caster;
    for (layers) |l| {
        if (@abs(l.x) > 64 or @abs(l.y) > 64 or @abs(l.spread) > 64 or l.blur > 32 or l.blur % 2 != 0 or (l.blur != 0 and l.blur < 4))
            return error.UnprovedExteriorPairPaint;
        // Both native scale-one rectangle mask implementations' exact
        // finite support are below 2r. Include one pixel each side for
        // independent border/caster device-snapping uncertainty. A too-big
        // envelope can only cause a hold, never publish existing ink away.
        const expand = (@max(0, l.spread) + 2 * @as(i32, @intCast(l.blur)) + 1) * unit;
        const dx = l.x * unit;
        const dy = l.y * unit;
        ink.l = @min(ink.l, caster.l + dx - expand);
        ink.r = @max(ink.r, caster.r + dx + expand);
        ink.t = @min(ink.t, caster.t + dy - expand);
        ink.b = @max(ink.b, caster.b + dy + expand);
    }
    return ink;
}

/// Caller owns definite non-transformed document geometry and viewport
/// mapping. A filtered/transformed/cloned ancestor cannot use this scope.
pub fn visible(caster: Rect, layers: [2]Layer, width: u32, height: u32, scroll: u32) Error!bool {
    if (width == 0 or height == 0 or width > 2048 or height > 2048 or scroll > 65536)
        return error.UnprovedExteriorPairPaint;
    const viewport: Rect = .{ .l = 0, .t = @as(i64, scroll) * unit, .r = @as(i64, width) * unit, .b = (@as(i64, scroll) + height) * unit };
    return overlaps(try support(caster, layers), viewport);
}

test "fractional document caster preserves actual paint after separate scroll" {
    const rect0: Rect = .{ .l = 650 * 64, .t = 1137 * 64 + 17, .r = 1240 * 64, .b = 1250 * 64 + 17 };
    const layers: [2]Layer = .{ .{ .x = 0, .y = 16, .blur = 32, .spread = -16 }, .{ .x = 0, .y = 0, .blur = 0, .spread = 1 } };
    try std.testing.expect(!try visible(rect0, layers, 1280, 800, 0));
    try std.testing.expect(try visible(rect0, layers, 1280, 800, 837));
    try std.testing.expect(try visible(.{ .l = 0, .t = 801 * 64, .r = 200 * 64, .b = 901 * 64 }, layers, 1280, 800, 0));
    var bad = layers;
    bad[0].blur = 33;
    try std.testing.expectError(error.UnprovedExteriorPairPaint, visible(rect0, bad, 1280, 800, 0));
}
