//! Detached, bounded CSS background geometry proof. No paint authorization.
const std = @import("std");
const hold = error.UnprovedRgb8BackgroundGeometry;
const limit: u32 = 32768 * 64;

pub const Rect = struct { x: i32, y: i32, w: u32, h: u32 };
pub const Source = struct { owner: u32, parent: u32, w: u16, h: u16 };
pub const Ratio = struct {
    numerator: u16,
    denominator: u16,
    fn supported(self: Ratio) bool {
        return self.numerator > 0 and self.numerator <= self.denominator and self.denominator <= 10000;
    }
};
pub const Mode = union(enum) {
    cover_center,
    intrinsic_independent_percent: struct { width: Ratio, height: Ratio, align_inline_end: bool, align_block_end: bool },
};
pub const Scope = struct {
    owner: u32,
    parent: u32,
    clip_owner: u32,
    local_paint_box: Rect,
    uniform_circular_radius: u32,
    no_repeat: bool,
    scroll_attachment: bool,
    same_resolved_positioning_and_clip_boxes: bool,
};
pub const Tile = struct { x: i64, y: i64, w: i64, h: i64, d: i64 };
pub const Fraction = struct { n: u64, d: u64 };
pub const Phase = struct { x: Fraction, y: Fraction };
pub const Geometry = struct {
    source: Source,
    clip: Rect,
    radius: u32,
    tile: Tile,

    /// Continuous source coordinates, not a sampling filter or coverage mask.
    pub fn phaseAt(g: Geometry, x: i32, y: i32) ?Phase {
        if (!insideRounded(g.clip, g.radius, x, y)) return null;
        const u = @as(i64, x) * g.tile.d - g.tile.x;
        const v = @as(i64, y) * g.tile.d - g.tile.y;
        if (u < 0 or v < 0 or u >= g.tile.w or v >= g.tile.h) return null;
        return .{
            .x = .{ .n = @as(u64, @intCast(u)) * g.source.w, .d = @intCast(g.tile.w) },
            .y = .{ .n = @as(u64, @intCast(v)) * g.source.h, .d = @intCast(g.tile.h) },
        };
    }
};

fn insideRounded(r: Rect, radius: u32, x: i32, y: i32) bool {
    const a = @as(i64, x) - r.x;
    const b = @as(i64, y) - r.y;
    if (a < 0 or b < 0 or a >= r.w or b >= r.h) return false;
    const rad: i64 = radius;
    if (rad == 0) return true;
    const dx = @max(@max(rad - a, a - (@as(i64, r.w) - rad)), 0);
    const dy = @max(@max(rad - b, b - (@as(i64, r.h) - rad)), 0);
    return dx * dx + dy * dy <= rad * rad;
}

pub fn resolve(scope: Scope, source: Source, mode: Mode) !Geometry {
    const q = scope.local_paint_box;
    if (scope.parent == 0 or scope.owner <= scope.parent or scope.clip_owner != scope.owner or
        source.owner != scope.owner or source.parent != scope.parent or !scope.no_repeat or
        !scope.scroll_attachment or !scope.same_resolved_positioning_and_clip_boxes or
        source.w == 0 or source.h == 0 or source.w > 256 or source.h > 256 or q.w == 0 or q.h == 0 or
        q.w > limit or q.h > limit or @abs(q.x) > limit or @abs(q.y) > limit or
        scope.uniform_circular_radius > @min(q.w, q.h) / 2) return hold;
    const w: i64 = q.w;
    const h: i64 = q.h;
    const sw: i64 = source.w;
    const sh: i64 = source.h;
    const tile: Tile = switch (mode) {
        .cover_center => fit: {
            const fit_width = w * sh >= h * sw;
            const d = 2 * (if (fit_width) sw else sh);
            const tw = if (fit_width) w * d else h * sw * 2;
            const th = if (fit_width) w * sh * 2 else h * d;
            break :fit .{
                .x = @as(i64, q.x) * d + @divExact(w * d - tw, 2),
                .y = @as(i64, q.y) * d + @divExact(h * d - th, 2),
                .w = tw,
                .h = th,
                .d = d,
            };
        },
        .intrinsic_independent_percent => |value| fit: {
            if (!value.width.supported() or !value.height.supported()) return hold;
            const d = @as(i64, value.width.denominator) * value.height.denominator;
            const tw = w * value.width.numerator * value.height.denominator;
            const th = h * value.height.numerator * value.width.denominator;
            break :fit .{
                .x = @as(i64, q.x) * d + (if (value.align_inline_end) w * d - tw else 0),
                .y = @as(i64, q.y) * d + (if (value.align_block_end) h * d - th else 0),
                .w = tw,
                .h = th,
                .d = d,
            };
        },
    };
    return .{ .source = source, .clip = q, .radius = scope.uniform_circular_radius, .tile = tile };
}

const asset: Source = .{ .owner = 224, .parent = 223, .w = 90, .h = 160 };
fn scopeFor(q: Rect, radius: u32) Scope {
    return .{ .owner = 224, .parent = 223, .clip_owner = 224, .local_paint_box = q, .uniform_circular_radius = radius, .no_repeat = true, .scroll_attachment = true, .same_resolved_positioning_and_clip_boxes = true };
}
const desktop: Mode = .{ .intrinsic_independent_percent = .{ .width = .{ .numerator = 3, .denominator = 5 }, .height = .{ .numerator = 1, .denominator = 1 }, .align_inline_end = true, .align_block_end = false } };
test "original compact cover crops without moving the source phase" {
    const g = try resolve(scopeFor(.{ .x = 0, .y = 51217, .w = 49152, .h = 33024 }, 0), asset, .cover_center);
    try std.testing.expectEqualDeep(Tile{ .x = 0, .y = 4326900, .w = 8847360, .h = 15728640, .d = 180 }, g.tile);
    const center = g.phaseAt(24576, 67729) orelse return hold;
    try std.testing.expectEqual(center.x.n, 45 * center.x.d);
    try std.testing.expectEqual(center.y.n, 80 * center.y.d);
    try std.testing.expect(g.phaseAt(10, 51216) == null);
}
test "original desktop explicit size right position and rounded ownership remain separate" {
    var scope = scopeFor(.{ .x = 2560, .y = 66065, .w = 78080, .h = 20672 }, 1024);
    const g = try resolve(scope, asset, desktop);
    try std.testing.expectEqualDeep(Tile{ .x = 168960, .y = 330325, .w = 234240, .h = 103360, .d = 5 }, g.tile);
    try std.testing.expect(g.phaseAt(80639, 66066) == null);
    try std.testing.expect(g.phaseAt(33791, 70000) == null);
    try std.testing.expect(g.phaseAt(33792, 70000) != null);
    const measured = g.phaseAt(40000, 70000) orelse return hold;
    try std.testing.expectEqual(@as(u64, 11), measured.x.n / measured.x.d);
    try std.testing.expectEqual(@as(u64, 30), measured.y.n / measured.y.d);
    scope.clip_owner = 221;
    try std.testing.expectError(hold, resolve(scope, asset, desktop));
    scope.clip_owner = scope.owner;
    scope.no_repeat = false;
    try std.testing.expectError(hold, resolve(scope, asset, desktop));
}
test "percent input cannot borrow an unresolved owner or divide by an empty basis" {
    var invalid = desktop;
    invalid.intrinsic_independent_percent.height.denominator = 0;
    const scope = scopeFor(.{ .x = -13, .y = -29, .w = 30000, .h = 12000 }, 5);
    try std.testing.expectError(hold, resolve(scope, asset, invalid));
    var foreign = asset;
    foreign.parent = 230;
    try std.testing.expectError(hold, resolve(scope, foreign, desktop));
}
