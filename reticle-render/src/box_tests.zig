//! Coverage of boxes, borders and shadows, below the pages that have them.

const std = @import("std");
const layout_mod = @import("layout");
const box_ring = @import("box_ring.zig");
const box_sdf = @import("box_sdf.zig");
const clip_state_mod = @import("clip_state.zig");
const corner_radii = @import("corner_radii.zig");
const shadow_mask = @import("shadow_mask.zig");

const testing = std.testing;
const Rect = layout_mod.Rect;
const Radii = corner_radii.ResolvedCornerRadii;
const IntClip = clip_state_mod.IntClip;
const Mask = @import("folded_mask.zig").Mask;

/// Nothing where the mask has nothing.
fn alphaAt(mask: *const Mask, x: i32, y: i32) i32 {
    const v = mask.visible;
    return if (x < v.x0 or x >= v.x1 or y < v.y0 or y >= v.y1) 0 else mask.at(x, y).alpha;
}

/// Asks for every pixel that the mask says it has.
fn touch(mask: *const Mask) !void {
    const v = mask.visible;
    if (mask.stretch) |s| try testing.expect(s.wider >= 0 and s.higher >= 0);
    var y = v.y0;
    while (y < v.y1) : (y += 1) {
        var x = v.x0;
        while (x < v.x1) : (x += 1) _ = mask.at(x, y);
    }
}

test {
    _ = @import("gradient_tests.zig");
    _ = @import("image_fit_tests.zig");
}

test "shadows and borders that end where coordinates do have a pixel for every place" {
    const end = 1_000_000;
    for ([_][2]f32{ .{ 999_900, 500 }, .{ 998_000, 5000 }, .{ 999_990, 400 }, .{ -1_000_300, 600 } }) |c| for ([_]f32{ 0, 100, 30 }) |radius| for ([_]bool{ false, true }) |upright| {
        errdefer std.debug.print("{any}, radius {d}, upright {}\n", .{ c, radius, upright });
        const rect: Rect = if (upright) .{ .x = -100, .y = c[0], .w = 300, .h = c[1] } else .{ .x = c[0], .y = -100, .w = c[1], .h = 300 };
        const from: i32 = if (c[0] < 0) -end - 50 else end - 3000;
        const clip: IntClip = if (upright) .{ .x0 = 0, .y0 = from, .x1 = 40, .y1 = from + 3050 } else .{ .x0 = from, .y0 = 0, .x1 = from + 3050, .y1 = 40 };
        const radii: Radii = .uniform(radius, rect.w, rect.h);
        if (try shadow_mask.ofBox(testing.allocator, rect, radii, 4, clip)) |shadow| {
            var mask = shadow;
            defer mask.deinit(testing.allocator);
            try touch(&mask);
        }
        const inner: Rect = .{ .x = rect.x + 9, .y = rect.y + 3, .w = rect.w - 14, .h = rect.h - 10 };
        if (try box_ring.coverage(testing.allocator, rect, radii, .{ .top = 3, .right = 5, .bottom = 7, .left = 9 }, inner, radii.insetEdges(3, 5, 7, 9, inner.w, inner.h), clip)) |ring| {
            var mask = ring;
            defer mask.deinit(testing.allocator);
            try touch(&mask);
        }
    };
}

test "a border of a box that is almost nothing has no outline" {
    const clip: IntClip = .{ .x0 = 0, .y0 = 0, .x1 = 3, .y1 = 3 };
    for ([_]f32{ 0, 1.5 }) |at| for ([_]f32{ 0, 0.0002 }) |radius| {
        const rect: Rect = .{ .x = at, .y = at, .w = 0.0005, .h = 0.0005 };
        const inner: Rect = .{ .x = at + 0.0001, .y = at + 0.0001, .w = 0.0003, .h = 0.0003 };
        const radii: Radii = .uniform(radius, rect.w, rect.h);
        const inner_radii = radii.insetEdges(0.0001, 0.0001, 0.0001, 0.0001, inner.w, inner.h);
        try testing.expectEqual(null, try box_ring.coverage(testing.allocator, rect, radii, .{ .top = 0.0001, .right = 0.0001, .bottom = 0.0001, .left = 0.0001 }, inner, inner_radii, clip));
    };
}

fn radiiOf(v: [8]f32) Radii {
    return .{ .tl_x = v[0], .tl_y = v[1], .tr_x = v[2], .tr_y = v[3], .br_x = v[4], .br_y = v[5], .bl_x = v[6], .bl_y = v[7] };
}

fn clipOf(width: i32, height: i32) IntClip {
    return .{ .x0 = 0, .y0 = 0, .x1 = width, .y1 = height };
}

test "a point near two opposite corners is outside if it is outside of either" {
    // Two circles of radius 4000 whose centres are the other two corners of the box.
    const box: Rect = .{ .x = -3990, .y = -3990, .w = 4000, .h = 4000 };
    for ([_]Radii{ radiiOf(.{ 4000, 4000, 0, 0, 4000, 4000, 0, 0 }), radiiOf(.{ 0, 0, 4000, 4000, 0, 0, 4000, 4000 }) }, 0..) |radii, i| {
        for ([_][2]f64{ .{ 0.5, 0.5 }, .{ -3980, -3980 }, .{ -2000, -2000 }, .{ -1165, -1165 }, .{ -1155, -1155 }, .{ -3000, -500 } }) |p| {
            const x = p[0];
            const y = p[1];
            const near = std.math.hypot(x - 10, y - 10) - 4000;
            const far = std.math.hypot(x + 3990, y + 3990) - 4000;
            // The second box is the first one from the other side.
            const px: f32 = @floatCast(if (i == 0) x else -3980 - x);
            errdefer std.debug.print("{d},{d}\n", .{ px, y });
            try testing.expectApproxEqAbs(@as(f32, @floatCast(@max(near, far))), box_sdf.roundedRectSdf(px, @floatCast(y), box, radii), 0.01);
        }
    }
    // Beside a corner that is as large as the box the other sides still end.
    const one = radiiOf(.{ 4000, 4000, 0, 0, 0, 0, 0, 0 });
    try testing.expectApproxEqAbs(-0.25, box_sdf.roundedRectSdf(9.75, -2000, box, one), 1e-3);
    try testing.expectApproxEqAbs(-0.25, box_sdf.roundedRectSdf(-2000, 9.75, box, one), 1e-3);
}

test "a hole that starts above the mask is still open" {
    // Skia's edges are sorted where they start, which is not where the mask does.
    const outer: Rect = .{ .x = -30, .y = -30, .w = 160, .h = 160 };
    const clip = clipOf(100, 100);
    const all: IntClip = .{ .x0 = 0, .y0 = -29, .x1 = 100, .y1 = 100 };
    for ([_]f32{ 0, 1, 7, 13, 25 }) |up| for ([_]f32{ 3, 9, 16, 25 }) |radius| {
        const hole: Rect = .{ .x = 12, .y = -up, .w = 70, .h = 80 };
        const radii: Radii = .uniform(radius, 70, 80);
        var cut = (try shadow_mask.around(testing.allocator, outer, hole, radii, 0, clip, clip)).?;
        defer cut.deinit(testing.allocator);
        var whole = (try shadow_mask.around(testing.allocator, outer, hole, radii, 0, all, all)).?;
        defer whole.deinit(testing.allocator);
        for (0..100) |row| for (0..100) |column| {
            const x: i32 = @intCast(column);
            const y: i32 = @intCast(row);
            errdefer std.debug.print("up {d}, radius {d}: {d},{d} is {d} instead of {d}\n", .{ up, radius, x, y, alphaAt(&cut, x, y), alphaAt(&whole, x, y) });
            try testing.expect(@abs(alphaAt(&cut, x, y) - alphaAt(&whole, x, y)) <= 9);
        };
    };
}

test "a part of a mask has the pixels of the whole" {
    const all = clipOf(120, 100);
    for ([_]f32{ 0, 1.2, 5 }) |sigma| for ([_]f32{ 0, 9, 40 }) |radius| {
        const rect: Rect = .{ .x = 15, .y = -8, .w = 90, .h = 95 };
        const outer: Rect = .{ .x = -40, .y = -40, .w = 220, .h = 200 };
        const radii: Radii = .uniform(radius, rect.w, rect.h);
        for ([_]bool{ false, true }) |hole| {
            var whole = (if (hole)
                try shadow_mask.around(testing.allocator, outer, rect, radii, sigma, all, all)
            else
                try shadow_mask.ofBox(testing.allocator, rect, radii, sigma, all)).?;
            defer whole.deinit(testing.allocator);
            var top: i32 = 0;
            while (top < 100) : (top += 23) {
                const clip: IntClip = .{ .x0 = 7, .y0 = top, .x1 = 98, .y1 = @min(100, top + 23) };
                var part = (if (hole)
                    try shadow_mask.around(testing.allocator, outer, rect, radii, sigma, all, clip)
                else
                    try shadow_mask.ofBox(testing.allocator, rect, radii, sigma, clip)) orelse continue;
                defer part.deinit(testing.allocator);
                var y = clip.y0;
                while (y < clip.y1) : (y += 1) {
                    var x = clip.x0;
                    while (x < clip.x1) : (x += 1) {
                        errdefer std.debug.print("sigma {d}, radius {d}, hole {}: {d},{d}\n", .{ sigma, radius, hole, x, y });
                        try testing.expectEqual(alphaAt(&whole, x, y), alphaAt(&part, x, y));
                    }
                }
            }
        }
    };
}

test "sharp boxes are blurred from the nearest pixels, and small ones from where they are" {
    const clip = clipOf(160, 140);
    // Of 0.25 and 0.75 Chrome paints 0 and 1; a half goes up.
    for ([_]struct { f32, f32, f32, f32 }{
        // Left and right side, and what they become.
        .{ 30.25, 100.25, 30, 100 }, .{ 30.75, 100.75, 31, 101 }, .{ 30.5, 100.5, 31, 101 },
        .{ 30.25, 100.75, 30, 101 }, .{ -20.5, 60.5, -20, 61 },
    }) |c| {
        errdefer std.debug.print("{any}\n", .{c});
        for ([_]bool{ false, true }) |upright| {
            const from: Rect = if (upright) .{ .x = 30, .y = c[0], .w = 90, .h = c[1] - c[0] } else .{ .x = c[0], .y = 30, .w = c[1] - c[0], .h = 90 };
            const to: Rect = if (upright) .{ .x = 30, .y = c[2], .w = 90, .h = c[3] - c[2] } else .{ .x = c[2], .y = 30, .w = c[3] - c[2], .h = 90 };
            var a = (try shadow_mask.ofBox(testing.allocator, from, .{}, 4, clip)).?;
            defer a.deinit(testing.allocator);
            var b = (try shadow_mask.ofBox(testing.allocator, to, .{}, 4, clip)).?;
            defer b.deinit(testing.allocator);
            try testing.expectEqual(b.visible, a.visible);
            var y = a.visible.y0;
            while (y < a.visible.y1) : (y += 1) {
                var x = a.visible.x0;
                while (x < a.visible.x1) : (x += 1) try testing.expectEqual(alphaAt(&b, x, y), alphaAt(&a, x, y));
            }
        }
    }
    // Hardly any blur: too little is left without the middle.
    for ([_]f32{ 0.01, 0.1, 0.16, 0.17, 0.33 }) |sigma| for ([_]f32{ 0, 0.25, 0.5, 0.75 }) |part| {
        var thin = (try shadow_mask.ofBox(testing.allocator, .{ .x = 9 + part, .y = 9.75, .w = 80.5, .h = 60.5 }, .{}, sigma, clip)).?;
        defer thin.deinit(testing.allocator);
        try testing.expectEqual(255, alphaAt(&thin, 50, 40));
        try testing.expectEqual(0, alphaAt(&thin, 50, 72));
    };
    // Too small for its blur, so the mask is of the box itself.
    var quarter = (try shadow_mask.ofBox(testing.allocator, .{ .x = 50.25, .y = 50, .w = 20, .h = 20 }, .{}, 4, clip)).?;
    defer quarter.deinit(testing.allocator);
    var rest = (try shadow_mask.ofBox(testing.allocator, .{ .x = 50.75, .y = 50, .w = 20, .h = 20 }, .{}, 4, clip)).?;
    defer rest.deinit(testing.allocator);
    try testing.expect(quarter.stretch == null and alphaAt(&quarter, 48, 60) > alphaAt(&rest, 48, 60));
}

test "sharp boxes whose sides lie where numbers have gaps keep their coverage" {
    const clip = clipOf(8, 8);
    // Next to these, 32 bits have no halves, or not even each whole number.
    for ([_]f32{ -4_194_303.5, -4_194_304.5, -8_388_607.5, -8_388_609, -8_388_611, -16_777_218 }) |far| {
        for ([_]f32{ 1, 1.25, 1.5, 2, 3.5, 5 }) |end| for ([_]f32{ 0.02, 0.125, 0.16 }) |sigma| for ([_]bool{ false, true }) |upright| {
            const long = end - far;
            const rect: Rect = if (upright) .{ .x = 0, .y = far, .w = 10, .h = long } else .{ .x = far, .y = 0, .w = long, .h = 10 };
            errdefer std.debug.print("{any}, sigma {d}\n", .{ rect, sigma });
            var mask = (try shadow_mask.ofBox(testing.allocator, rect, .{}, sigma, clip)).?;
            defer mask.deinit(testing.allocator);
            // Such a blur stays within a pixel. The side itself is where the sum of 32 bits is.
            const side = far + long;
            for (0..8) |i| {
                const at: i32 = @intCast(i);
                const start: f32 = @floatFromInt(i);
                const alpha = if (upright) alphaAt(&mask, 3, at) else alphaAt(&mask, at, 3);
                if (start + 1 <= side) try testing.expectEqual(255, alpha);
                if (start >= side) try testing.expectEqual(0, alpha);
            }
        };
    }
}

test "a middle that is repeated must be in the mask" {
    const bounds: IntClip = .{ .x0 = -5, .y0 = 7, .x1 = -2, .y1 = 11 };
    const good: Mask.Stretch = .{ .column = 2, .row = 3, .wider = 9, .higher = 9 };
    try testing.expect(good.fits(bounds));
    for ([_]Mask.Stretch{
        .{ .column = 3, .row = 3, .wider = 9, .higher = 9 },  .{ .column = 2, .row = 4, .wider = 9, .higher = 9 },
        .{ .column = -1, .row = 3, .wider = 9, .higher = 9 }, .{ .column = 2, .row = -1, .wider = 9, .higher = 9 },
        .{ .column = 2, .row = 3, .wider = -1, .higher = 9 }, .{ .column = 2, .row = 3, .wider = 9, .higher = -1 },
    }) |bad| try testing.expect(!bad.fits(bounds));
    // Nobody asks for one that is not.
    try testing.expect((Mask.Stretch{ .column = 3, .row = 4, .wider = 0, .higher = 0 }).fits(bounds));
}

test "huge radii are round and those without sense are none" {
    const inf = std.math.inf(f32);
    var wild = radiiOf(.{ std.math.nan(f32), 5, 5, inf, 7, 7, -1, 7 });
    wild.clampToBox(100, 100);
    for ([_]f32{ 0, 0, 0, 100, 0, 0, 0, 0 }, [_]f32{ wild.tl_x, wild.tl_y, wild.tr_x, wild.tr_y, wild.br_x, wild.br_y, wild.bl_x, wild.bl_y }) |want, got| {
        try testing.expectApproxEqAbs(want, got, 0.001);
    }
    try testing.expectApproxEqAbs(50, Radii.uniform(3.4e38, 100, 100).tl_x, 0.001);
}
