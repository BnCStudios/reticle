//! Bounds for noninteracting absolute paint children in a measured relative
//! containing padding box. CSS match, transform/clip/stacking predicates,
//! actual glyph/paint programs and cross-context paint must be proved by
//! the renderer before it consumes these rectangles.
const std = @import("std");
const units_per_px = 64;
const max_axis = 4096 * units_per_px;
const max_overhang = 16 * units_per_px;
const max_layers = 8;
pub const Rect = struct { x: i32, y: i32, width: u32, height: u32 };
pub const Axis = struct { near: ?i32 = null, far: ?i32 = null, extent: ?u32 = null };
pub const Layer = union(enum) {
    // Declared ordinal comes from the actual DOM's normal paint ordering
    // within this one relative auto-z wrapper, not sorted by kind.
    label,
    decor: struct { x: Axis, y: Axis },
};
pub const Positioned = union(enum) { label, decor: Rect };

fn solveOne(origin: i32, extent: u32, a: Axis) !struct { x: i32, w: u32 } {
    if (extent == 0 or extent > max_axis or @abs(origin) > max_axis)
        return error.UnprovedOrnamentContainingBlock;
    const containing: i64 = @intCast(extent);
    const near: ?i64 = if (a.near) |v| @as(i64, v) else null;
    const far: ?i64 = if (a.far) |v| @as(i64, v) else null;
    const bounds = result: {
        if (a.extent) |specified| {
            if (specified == 0 or specified > max_axis or (near == null) == (far == null))
                return error.UnprovedOrnamentPosition;
            break :result .{ near orelse (containing - far.? - specified), @as(i64, specified) };
        }
        if (near == null or far == null) return error.UnprovedOrnamentPosition;
        break :result .{ near.?, containing - near.? - far.? };
    };
    const x, const w = bounds;
    if (w <= 0 or w > max_axis or x < -max_overhang or x + w > containing + max_overhang)
        return error.UnprovedOrnamentPosition;
    return .{ .x = @intCast(origin + x), .w = @intCast(w) };
}

pub fn solve(container: Rect, layers: []const Layer, output: []Positioned) !void {
    if (layers.len == 0 or layers.len > max_layers or output.len != layers.len) return error.UnprovedOrnamentPosition;
    var staged: [max_layers]Positioned = undefined;
    var saw_label = false;
    for (layers, staged[0..layers.len]) |layer, *out| switch (layer) {
        .label => {
            if (saw_label) return error.UnprovedOrnamentPosition;
            out.* = .label;
            saw_label = true;
        },
        .decor => |decor| {
            const h = try solveOne(container.x, container.width, decor.x);
            const v = try solveOne(container.y, container.height, decor.y);
            out.* = .{ .decor = .{ .x = h.x, .y = v.x, .width = h.w, .height = v.w } };
        },
    };
    if (!saw_label) return error.UnprovedOrnamentPosition;
    @memcpy(output, staged[0..layers.len]);
}

test "real measured 40 by 24 padded relative host retains inset fill and four negative edge placements" {
    const px = units_per_px;
    const width: u32 = 5 * px;
    const neg: i32 = -2 * px;
    const start: Axis = .{ .near = neg, .extent = width };
    const end: Axis = .{ .far = neg, .extent = width };
    const both: Axis = .{ .near = 0, .far = 0 };
    const layers: []const Layer = &.{
        .{ .decor = .{ .x = both, .y = both } },   .label,
        .{ .decor = .{ .x = start, .y = start } }, .{ .decor = .{ .x = end, .y = start } },
        .{ .decor = .{ .x = start, .y = end } },   .{ .decor = .{ .x = end, .y = end } },
    };
    var out: [6]Positioned = undefined;
    try solve(.{ .x = 1172 * px, .y = 16 * px, .width = 40 * px, .height = 24 * px }, layers, &out);
    try std.testing.expectEqualDeep([6]Positioned{
        .{ .decor = .{ .x = 1172 * px, .y = 16 * px, .width = 40 * px, .height = 24 * px } },
        .label,
        .{ .decor = .{ .x = 1170 * px, .y = 14 * px, .width = width, .height = width } },
        .{ .decor = .{ .x = 1209 * px, .y = 14 * px, .width = width, .height = width } },
        .{ .decor = .{ .x = 1170 * px, .y = 37 * px, .width = width, .height = width } },
        .{ .decor = .{ .x = 1209 * px, .y = 37 * px, .width = width, .height = width } },
    }, out);
}

test "ambiguous auto, overconstrained and crossing bounds refuse without emitting a partial paint recipe" {
    var prior: [2]Positioned = @splat(.label);
    const box: Rect = .{ .x = 64, .y = 64, .width = 1024, .height = 1280 };
    const near: Axis = .{ .near = 0, .extent = 64 };
    for ([_]Axis{ .{}, .{ .near = 64, .far = 64, .extent = 64 }, .{ .near = -4096, .extent = 64 }, .{ .far = 2000, .extent = 64 } }) |x| {
        try std.testing.expectError(error.UnprovedOrnamentPosition, solve(box, &.{ .label, .{ .decor = .{ .x = x, .y = near } } }, &prior));
        try std.testing.expectEqualDeep([2]Positioned{ .label, .label }, prior);
    }
}
