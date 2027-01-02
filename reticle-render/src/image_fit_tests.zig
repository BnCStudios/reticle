//! `object-fit` and `object-position`.

const std = @import("std");
const layout_mod = @import("layout");
const image_fit = @import("image_fit.zig");

const t = std.testing;
const Rect = layout_mod.Rect;
const Position2D = image_fit.Position2D;
const ObjectFit = image_fit.ObjectFit;

const nothing: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 };
const box: Rect = .{ .x = 10, .y = 20, .w = 200, .h = 100 };

fn expectPlaced(want: Rect, img_w: f32, img_h: f32, mode: ObjectFit, pos: Position2D) !void {
    try t.expectEqual(want, image_fit.placeObjectFit(box, img_w, img_h, mode, pos));
}

test "object-fit fill stretches to the box" {
    try expectPlaced(box, 50, 50, .fill, .center);
    try expectPlaced(box, 1000, 10, .fill, .top_left);
}

test "object-fit contain keeps the whole image inside" {
    try expectPlaced(.{ .x = 60, .y = 20, .w = 100, .h = 100 }, 50, 50, .contain, .center);
    try expectPlaced(.{ .x = 10, .y = 45, .w = 200, .h = 50 }, 400, 100, .contain, .center);
    try expectPlaced(.{ .x = 10, .y = 20, .w = 100, .h = 100 }, 50, 50, .contain, .top_left);
}

test "object-fit cover fills the box and overflows one side" {
    try expectPlaced(.{ .x = 10, .y = -30, .w = 200, .h = 200 }, 50, 50, .cover, .center);
    try expectPlaced(.{ .x = -90, .y = 20, .w = 400, .h = 100 }, 400, 100, .cover, .center);
    try expectPlaced(.{ .x = 10, .y = 20, .w = 200, .h = 200 }, 50, 50, .cover, .top_left);
}

test "object-fit none keeps the image size" {
    try expectPlaced(.{ .x = 85, .y = 45, .w = 50, .h = 50 }, 50, 50, .none, .center);
    try expectPlaced(.{ .x = -90, .y = -30, .w = 400, .h = 200 }, 400, 200, .none, .center);
}

test "object-fit scale-down takes the smaller of none and contain" {
    try expectPlaced(.{ .x = 85, .y = 45, .w = 50, .h = 50 }, 50, 50, .scale_down, .center);
    try expectPlaced(.{ .x = 10, .y = 20, .w = 200, .h = 100 }, 400, 200, .scale_down, .center);
    try expectPlaced(.{ .x = 60, .y = 20, .w = 100, .h = 100 }, 300, 300, .scale_down, .center);
}

test "object-position shares the free space and adds a length" {
    const pos: Position2D = .{ .x_pct = 1.0, .x_px = -5, .y_pct = 0.25, .y_px = 3 };
    try expectPlaced(.{ .x = 155, .y = 35.5, .w = 50, .h = 50 }, 50, 50, .none, pos);
    const off = pos.resolve(200, 100, 50, 50);
    try t.expectEqual(@as([2]f32, .{ 145, 15.5 }), [2]f32{ off.x, off.y });
}

test "object-position center may come before left or right" {
    const fallback: Position2D = .{ .x_px = -7, .y_px = -9 };
    try t.expectEqual(Position2D{ .x_pct = 0, .y_pct = 0.5 }, try image_fit.parsePosition2D(t.allocator, "center left", .{}, fallback));
    try t.expectEqual(Position2D{ .x_pct = 1, .y_pct = 0.5 }, try image_fit.parsePosition2D(t.allocator, "center right", .{}, fallback));
}

test "a position can be a calculation, or start at any edge" {
    const fallback: Position2D = .{ .x_px = -7, .y_px = -9 };
    for ([_]struct { []const u8, Position2D }{
        .{ "calc(50px + 50%) calc(100% - 30px)", .{ .x_pct = 0.5, .x_px = 50, .y_pct = 1, .y_px = -30 } },
        .{ "calc( 2 * 4px )", .{ .x_px = 8, .y_pct = 0.5 } },
        .{ "right 10px center", .{ .x_pct = 1, .x_px = -10, .y_pct = 0.5 } },
        .{ "center bottom 25%", .{ .x_pct = 0.5, .y_pct = 0.75 } },
        .{ "bottom calc(10% + 2px) left 3px", .{ .x_px = 3, .y_pct = 0.9, .y_px = -2 } },
        .{ "top right 1em", .{ .x_pct = 1, .x_px = -16 } },
        .{ "left 1px right 2px", fallback },
        .{ "left 1px 2px", fallback },
        .{ "1px 2px left", fallback },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const at = try image_fit.parsePosition2D(t.allocator, case[0], .{}, fallback);
        inline for (.{ "x_pct", "x_px", "y_pct", "y_px" }) |name| try t.expectApproxEqAbs(@field(case[1], name), @field(at, name), 1e-5);
        try t.expectEqual(.{ null, null }, .{ at.x_calc, at.y_calc });
    }
}

test "a position that is not linear waits for the free space" {
    var arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena.deinit();
    // The free space is 100 by 40, and then 10 by -20.
    for ([_]struct { []const u8, [4]f32 }{
        .{ "min(50%, 40px)", .{ 40, 20, 5, -10 } },
        .{ "max(10%, 1em) clamp(3px, 50%, 9px)", .{ 16, 9, 16, 3 } },
        .{ "right min(50%, 40px) bottom max(25%, 4px)", .{ 60, 30, 5, -24 } },
        .{ "calc(min(50%, 40px) + 1px) min(1px, 2px)", .{ 41, 1, 6, 1 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const pos = try image_fit.parsePosition2D(arena.allocator(), case[0], .{}, .center);
        const wide = pos.resolve(110, 50, 10, 10);
        const narrow = pos.resolve(20, 10, 10, 30);
        for (case[1], [_]f32{ wide.x, wide.y, narrow.x, narrow.y }) |expected, actual| try t.expectApproxEqAbs(expected, actual, 1e-4);
    }
}

test "object-fit extreme and non-finite sizes give finite rectangles" {
    const nan = std.math.nan(f32);
    const inf = std.math.inf(f32);
    const values = [_]f32{
        nan,  inf,   -inf,  std.math.floatMax(f32), -std.math.floatMax(f32),
        1e30, 1e-30, 1e-45, 0.0,                    -0.0,
        -1.0, 1.0,   100.0,
    };
    const positions = [_]Position2D{
        .center,
        .{ .x_pct = nan, .y_px = inf },
        .{ .x_px = std.math.floatMax(f32), .y_pct = -std.math.floatMax(f32) },
    };
    for (std.enums.values(ObjectFit)) |mode| {
        for (positions) |pos| {
            for (values) |bw| {
                for (values) |iw| {
                    for (values) |ih| {
                        const r = image_fit.placeObjectFit(.{ .x = 0, .y = 0, .w = bw, .h = 100 }, iw, ih, mode, pos);
                        const r2 = image_fit.placeObjectFit(.{ .x = bw, .y = iw, .w = 100, .h = ih }, 3, 4, mode, pos);
                        for ([_]Rect{ r, r2 }) |out| {
                            for ([_]f32{ out.x, out.y, out.w, out.h }) |v| {
                                try t.expect(std.math.isFinite(v));
                            }
                        }
                    }
                }
            }
        }
    }
}

test "object-fit non-finite inputs draw nothing and empty sizes keep the box" {
    const nan = std.math.nan(f32);
    const inf = std.math.inf(f32);
    for (std.enums.values(ObjectFit)) |mode| {
        try t.expectEqual(nothing, image_fit.placeObjectFit(box, nan, 50, mode, .center));
        try t.expectEqual(nothing, image_fit.placeObjectFit(box, 50, inf, mode, .center));
        try t.expectEqual(nothing, image_fit.placeObjectFit(.{ .x = 0, .y = 0, .w = inf, .h = 100 }, 50, 50, mode, .center));
        try t.expectEqual(nothing, image_fit.placeObjectFit(.{ .x = nan, .y = 0, .w = 9, .h = 9 }, 50, 50, mode, .center));

        try expectPlaced(box, 0, 50, mode, .center);
        try expectPlaced(box, 50, -1, mode, .center);
        const flat: Rect = .{ .x = 1, .y = 2, .w = 0, .h = 100 };
        try t.expectEqual(flat, image_fit.placeObjectFit(flat, 50, 50, mode, .center));
    }
    // A scale that overflows leaves nothing to draw.
    try t.expectEqual(nothing, image_fit.placeObjectFit(box, 1e-45, 50, .cover, .center));
    // Contain takes the finite side of the same pair.
    const thin = image_fit.placeObjectFit(box, 1e-45, 50, .contain, .center);
    try t.expectEqual(100, thin.h);
}

test "object-fit of an image much smaller than a pixel" {
    // The scale is about 1e39, which no `f32` holds.
    const tiny: f32 = 1e-37;
    try expectPlaced(.{ .x = 60, .y = 20, .w = 100, .h = 100 }, tiny, tiny, .contain, .center);
    try expectPlaced(.{ .x = 10, .y = -30, .w = 200, .h = 200 }, tiny, tiny, .cover, .center);
    try expectPlaced(.{ .x = 110, .y = 70, .w = tiny, .h = tiny }, tiny, tiny, .scale_down, .center);
    try t.expectEqual(Rect{ .x = 0, .y = 0, .w = 100, .h = 100 }, image_fit.placeObjectFit(.{ .x = 0, .y = 0, .w = 100, .h = 100 }, tiny, tiny, .contain, .center));
}
